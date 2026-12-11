"""Operate the shipped UI on the disposable hosted emulator after cold start."""

import base64
import json
import os
import re
import secrets
import shlex
import socket
import subprocess
import sys
import tempfile
import time
import xml.etree.ElementTree as ET
from pathlib import Path


PACKAGE = "dev.pocketops.candidate"
PROFILE = "HostedSSH"
VAULT = f"/data/user/0/{PACKAGE}/no_backup/ssh-vault"
PIN = "824763"
SAVE_OUTCOMES = {
    "凭据已加密保存。": "complete",
    "新凭据已加密保存。旧密钥会在下次更换或移除时重试清理。": "cleanup-pending",
}


class AcceptanceError(Exception):
    pass


def require(condition, reason):
    if not condition:
        raise AcceptanceError(reason)


def run(*args, data=None, timeout=15, check=True):
    # Neither shell arguments nor emulator output are published. UI input is synthetic.
    result = subprocess.run(args, input=data, capture_output=True, timeout=timeout)
    require(not check or result.returncode == 0, f"{Path(args[0]).name} operation failed")
    return result


def wait_for(probe, reason, seconds=25):
    deadline = time.monotonic() + seconds
    while time.monotonic() < deadline:
        result = probe()
        if result:
            return result
        time.sleep(0.4)
    raise AcceptanceError(reason)


class Device:
    def __init__(self, adb, report):
        self.adb = adb
        self.report = report

    def shell(self, *args, check=True):
        return run(self.adb, "shell", shlex.join(args), check=check).stdout.decode().strip()

    def nodes(self):
        try:
            path = "/data/local/tmp/pocketops-ui.xml"
            dump = run(self.adb, "exec-out", f"uiautomator dump {path} && cat {path}",
                       timeout=8, check=False)
            header, marker, xml = dump.stdout.partition(b"<?xml")
            if dump.returncode or not marker or b"dumped to" not in header:
                return []
            return list(ET.fromstring(marker + xml).iter("node"))
        except (ET.ParseError, subprocess.TimeoutExpired):
            return []

    def node(self, label):
        for node in self.nodes():
            labels = (node.get("text", "") + "\n" + node.get("content-desc", "")).splitlines()
            if node.get("enabled") == "true" and (
                label == node.get("resource-id") or label in (value.strip() for value in labels)
            ):
                if (area := re.fullmatch(r"\[(\d+),(\d+)\]\[(\d+),(\d+)\]", node.get("bounds", ""))):
                    left, top, right, bottom = map(int, area.groups())
                    if left < right and top < bottom:
                        return left, top, right, bottom
        return None

    def expect(self, label):
        return wait_for(lambda: self.node(label), f"visible control missing: {label}")

    def tap(self, label):
        left, top, right, bottom = self.expect(label)
        self.shell("input", "tap", str((left + right) // 2), str((top + bottom) // 2))

    def long_press_start_of_editor(self, label):
        left, top, right, bottom = self.expect(label)
        # Flutter collapses the selection when pressed past the last glyph.
        x, y = str(left + (right - left) // 4), str((top + bottom) // 2)
        self.shell("input", "swipe", x, y, x, y, "650")

    def expect_draft(self, text, phase):
        def matches():
            return any(node.get("class") == "android.widget.EditText"
                       and node.get("text") == text for node in self.nodes())
        wait_for(matches, f"terminal draft differs at {phase}")
        print(f"terminalDraft={phase}", file=self.report, flush=True)

    def keys(self, *keys):
        self.shell("input", "keyevent", *keys)

    def text(self, value):
        self.shell("input", "text", value.replace(" ", "%s"))

    def field(self, label, text, *, del_count=0):
        self.tap(label)
        self.ime(True)
        if del_count:
            self.keys("KEYCODE_MOVE_END", *(["KEYCODE_DEL"] * del_count))
        self.text(text)
        self.keys("KEYCODE_BACK")
        self.ime(False)

    def ime(self, visible):
        marker = f"mInputShown={str(visible).lower()}"
        wait_for(lambda: marker in self.shell("dumpsys", "input_method"),
                 f"Android keyboard did not become {'visible' if visible else 'hidden'}", seconds=10)

    def focused_window(self):
        # API 36 reports mCurrentFocus in the display dump, outside the window list.
        displays = self.shell("dumpsys", "window", "displays")
        focus = re.search(r"(?m)^\s*mCurrentFocus=Window\{[^}\n]* u\d+ ([A-Za-z0-9._$/]+)\}", displays)
        return focus[1] if focus else None

    def confirmation(self, phase, *, cancel=False):
        def visible():
            activity = self.shell("dumpsys", "activity", "activities")
            if re.search(r"topResumedActivity=.*com\.android\.settings/[^ }]*ConfirmLockPassword", activity):
                return "settings-credential"
            # The credential intent can use SystemUI's BiometricPrompt window
            # while Settings remains the resumed activity.
            if self.focused_window() == "BiometricPrompt":
                return "systemui-credential"
            return None

        print(f"credentialPhase={phase}", file=self.report, flush=True)
        surface = wait_for(visible, f"{phase}: system credential prompt did not appear", seconds=20)
        print(f"credentialSurface={surface}", file=self.report, flush=True)
        if cancel:
            self.keys("KEYCODE_BACK")
            time.sleep(0.7)
            if visible():
                self.keys("KEYCODE_BACK")
            wait_for(lambda: not visible(), f"{phase}: system prompt did not dismiss", seconds=8)
        else:
            field = ("com.android.systemui:id/lockPassword" if surface == "systemui-credential"
                     else "com.android.settings:id/password_entry")
            self.tap(field)
            def focused_editors():
                return [node for node in self.nodes() if node.get("resource-id") == field
                        and node.get("focused") == "true" and node.get("enabled") == "true"]

            editors = wait_for(focused_editors, f"{phase}: system credential input did not receive focus", seconds=8)
            print("credentialInput=focused", file=self.report, flush=True)
            self.report_node("credentialEditor", editors[0])
            self.keys(*(f"KEYCODE_{digit}" for digit in PIN), "KEYCODE_ENTER")
            wait_for(lambda: not visible(), f"{phase}: system prompt did not accept submission", seconds=8)
        wait_for(lambda: self.resumed_activity() == f"{PACKAGE}/.MainActivity",
                 f"{phase}: app did not return to the foreground", seconds=12)

    def resumed_activity(self):
        activities = self.shell("dumpsys", "activity", "activities", check=False)
        component = re.search(r"topResumedActivity=[^}\n]* ([A-Za-z0-9._$]+/[A-Za-z0-9._$]+) t\d+", activities)
        return component[1] if component else None

    def report_node(self, prefix, node):
        fields = {"resource-id": r"[A-Za-z0-9._:/]+", "class": r"[A-Za-z0-9._$]+",
                  "bounds": r"\[\d+,\d+\]\[\d+,\d+\]", "enabled": r"true|false", "focused": r"true|false"}
        values = [f"{key}:{value}" for key, pattern in fields.items()
                  if (value := node.get(key, "")) and re.fullmatch(pattern, value)]
        print(f"{prefix}={' '.join(values)}", file=self.report, flush=True)

    def report_credential_failure(self):
        if component := self.resumed_activity():
            print(f"credentialTopActivity={component}", file=self.report, flush=True)
        focus = self.focused_window()
        if focus:
            print(f"credentialWindow={focus}", file=self.report, flush=True)
        ime = self.shell("dumpsys", "input_method", check=False)
        if shown := re.search(r"\bmInputShown=(true|false)\b", ime):
            print(f"credentialImeShown={shown[1]}", file=self.report, flush=True)
        labels = {
            "请先设置安全的设备锁屏凭据。": "no-device-lock",
            "已取消设备授权。": "cancelled",
            "设备凭据不可用，请重新授权或录入。": "credential-unavailable",
            "凭据无法读取或私钥格式不受支持，请重新录入。": "read-failed",
            "服务器拒绝或未完成认证，请核对账号和凭据。": "authentication-failed",
            "连接超时，请检查网络后手动重试。": "connection-timeout",
            "传输已断开，活动通道已失效。": "transport-closed",
            "SSH 握手或协议失败，请核对服务器设置。": "protocol-failed",
            "本地数据无法保存或读取。": "storage-failed",
            "路径上有服务器尚未录入凭据。": "missing-credential",
            "请设置安全的设备锁屏凭据。": "connection-no-device-lock",
            "正在授权并认证当前一跳": "authenticating",
            "未连接": "idle",
            "连接失败": "connection-failed",
            "已连接": "connected",
            "打开终端": "terminal-visible",
            "请检查凭据长度和格式。私钥需要 OpenSSH 格式及对应公钥。": "invalid-form",
            "加密保存": "form-still-open",
            **SAVE_OUTCOMES,
        }
        for node in self.nodes():
            if node.get("resource-id") in ("com.android.systemui:id/lockPassword", "com.android.settings:id/password_entry"):
                self.report_node("credentialEditor", node)
            for label in (node.get("text", "") + "\n" + node.get("content-desc", "")).strip().splitlines():
                if label in labels:
                    print(f"credentialUiState={labels[label]}", file=self.report, flush=True)
        pid = self.shell("pidof", PACKAGE, check=False)
        print(f"credentialAppProcess={'present' if pid.isdigit() else 'absent-or-unavailable'}", file=self.report, flush=True)
        exits = self.shell("dumpsys", "activity", "exit-info", PACKAGE, check=False)
        reasons = re.findall(r"\breason=\d+ \(([A-Z_]+)\)", exits)
        if reasons:
            print(f"credentialExitReasons={','.join(reasons[:4])}", file=self.report, flush=True)
        if pid.isdigit():
            markers = self.shell("logcat", "-d", "--pid", pid, "-v", "raw", "-s",
                                 "PocketOpsVault:D", "*:S", check=False)
            stages = {"prompt-no-secure-intent", "prompt-busy", "prompt-app-not-resumed", "prompt-launched",
                      "prompt-activity-missing", "prompt-activity-denied", "prompt-approved", "prompt-cancelled",
                      "request-expired", "request-device-locked", "request-key-invalidated", "request-auth-unavailable",
                      "request-failed", "decrypt", "decrypt-succeeded", "save-succeeded", "save-cleanup-pending"}
            for event in markers.splitlines()[-24:]:
                if event in stages:
                    print(f"credentialNativeEvent={event}", file=self.report, flush=True)

    def save_outcome(self):
        def visible_outcome():
            for node in self.nodes():
                labels = (node.get("text", "") + "\n" + node.get("content-desc", "")).splitlines()
                for label in labels:
                    if label.strip() in SAVE_OUTCOMES:
                        return SAVE_OUTCOMES[label.strip()]
            return None

        outcome = wait_for(visible_outcome, "encrypted credential save result not visible")
        print(f"credentialSaveOutcome={outcome}", file=self.report, flush=True)
        return outcome

    def launch(self):
        self.shell("am", "start", "-n", f"{PACKAGE}/.MainActivity")
        self.expect("PocketOps")

    def unlocked_adbd(self):
        run(self.adb, "root", check=False)
        run(self.adb, "wait-for-device", timeout=30)
        return self.shell("id", "-u") == "0"

    def decryptions(self, debug):
        if not debug:
            return None
        pid = self.shell("pidof", PACKAGE)
        require(pid.isdigit(), "app process missing while observing native decryption")
        output = self.shell("logcat", "-d", "--pid", pid, "-v", "raw", "-s", "PocketOpsVault:D", "*:S")
        return output.splitlines().count("decrypt")

    def select_profile(self):
        self.tap(PROFILE)
        self.expect("连接路径")

    def save_dialog(self, password):
        self.tap("profile-actions")
        self.tap("录入或更换凭据")
        self.field("credential-password", password)
        self.tap("加密保存")


class LoopbackSsh:
    def __init__(self, directory):
        self.directory = directory
        self.log = directory / "sshd.log"
        self.pid = directory / "sshd.pid"
        self.config = directory / "sshd.conf"
        self.host_key = directory / "fixture_host"
        self.account = f"pocketci{os.getpid()}"
        self.created_account = False
        self.password = secrets.token_hex(18)
        with socket.socket() as listener:
            listener.bind(("127.0.0.1", 0))
            self.port = listener.getsockname()[1]

    def start(self):
        require(Path("/usr/sbin/sshd").is_file(), "loopback OpenSSH server is unavailable")
        self.directory.chmod(0o711)
        home = self.directory / "home"
        run("sudo", "-n", "install", "-d", "-m", "0755", "/run/sshd")
        run("sudo", "-n", "useradd", "--user-group", "--no-create-home", "-d", str(home), "-s", "/bin/bash", self.account)
        self.created_account = True
        home.mkdir()
        run("sudo", "-n", "chgrp", self.account, str(home))
        home.chmod(0o770)
        run("sudo", "-n", "chpasswd", data=f"{self.account}:{self.password}\n".encode())
        self.generate_host_key()
        self.log.touch(mode=0o600)
        # This target accepts one synthetic user. The PTY runs a byte recorder,
        # so typing a command into this emulator never executes a shell command.
        self.received = home / "terminal-input"
        self.config.write_text(f"""AddressFamily inet
ListenAddress 127.0.0.1
Port {self.port}
PidFile {self.pid}
HostKey {self.host_key}
AllowUsers {self.account}
AuthenticationMethods password
PasswordAuthentication yes
KbdInteractiveAuthentication no
PubkeyAuthentication no
PermitEmptyPasswords no
PermitRootLogin no
UsePAM no
DisableForwarding yes
LogLevel DEBUG2
ForceCommand /bin/stty -icanon -echo; exec /usr/bin/tee {self.received}
""")
        self.start_listener()

    def generate_host_key(self):
        public_key = self.host_key.with_suffix(".pub")
        self.host_key.unlink(missing_ok=True)
        public_key.unlink(missing_ok=True)
        run("ssh-keygen", "-q", "-t", "ed25519", "-N", "", "-f", str(self.host_key))
        self.key = public_key.read_text().split()[:2]

    def start_listener(self):
        run("sudo", "-n", "/usr/sbin/sshd", "-f", str(self.config), "-E", str(self.log))

    def stop_listener(self):
        if self.pid.exists():
            run("sudo", "-n", "kill", self.pid.read_text().strip(), check=False)

    def rotate_host(self):
        self.stop_listener()
        wait_for(lambda: not self.pid.exists(), "synthetic host listener did not stop")
        self.generate_host_key()
        self.start_listener()

    def close(self):
        self.stop_listener()
        if self.created_account:
            run("sudo", "-n", "userdel", self.account, check=False)

    def counts(self):
        data = self.log.read_text()
        prefix = f"userauth-request for user {self.account} "
        return (data.count(prefix),
                data.count(f"{prefix}service ssh-connection method password"),
                data.count(f"Accepted password for {self.account} "))


def inspect_row(device, path, password):
    data = device.shell("cat", path)
    row = json.loads(data)
    iv = base64.b64decode(row["iv"], validate=True)
    ciphertext = base64.b64decode(row["ciphertext"], validate=True)
    require(row["version"] == 1 and len(iv) == 12 and len(ciphertext) == len(password) + 16,
            "vault record did not match the AES-GCM nonce and tag format")
    require(row["publicKey"] == "", "password fixture unexpectedly has public key metadata")
    require(password not in data and password.encode() not in ciphertext,
            "vault row contains an unencrypted synthetic credential")
    ident = Path(path).stem
    require(re.fullmatch(rf"pocketops\.candidate\.ssh\.v1\.{ident}\.[0-9a-f-]{{36}}", row["alias"]),
            "vault alias does not match the profile namespace")
    return data, row


def live_aliases(device, uid):
    # The pinned API 36 image uses Keystore2 APP domain, UID namespace, live state 1.
    query = ("SELECT alias FROM keyentry WHERE domain=0 AND state=1 AND namespace="
             f"{uid} AND CAST(alias AS TEXT) LIKE 'pocketops.candidate.ssh.v1.%';")
    return device.shell("sqlite3", "-readonly", "/data/misc/keystore/persistent.sqlite", query).splitlines()


def acceptance(device, ssh, report):
    def passed(check, evidence):
        print(f"{check}=VERIFIED ({evidence})", file=report, flush=True)

    adb_root = device.unlocked_adbd()
    aliases_available = adb_root and device.shell(
        "sqlite3", "-readonly", "/data/misc/keystore/persistent.sqlite",
        "SELECT COUNT(*) FROM keyentry WHERE 0;", check=False,
    ) == "0"
    package = device.shell("dumpsys", "package", PACKAGE)
    api_level = device.shell("getprop", "ro.build.version.sdk")
    require(api_level == "36", "device acceptance requires the Android API 36 image")
    print(f"androidApi={api_level}", file=report, flush=True)
    systemui = device.shell("dumpsys", "package", "com.android.systemui")
    if version := re.search(r"\bversionCode=(\d+)\b", systemui):
        print(f"systemUiVersionCode={version[1]}", file=report, flush=True)
    flags = re.search(r"\b(?:pkgFlags|flags)=\[([^\]]+)\]", package)
    require(flags and "ALLOW_BACKUP" not in flags[1].split(), "installed package permits backup or its flags are unavailable")
    debug = "DEBUGGABLE" in flags[1].split()
    uid = re.search(r"\b(?:appId|userId)=(\d+)", package)
    require(uid, "installed app UID unavailable")
    passed("backupExclusion", "installed package ALLOW_BACKUP is absent; backup and transfer rules are reviewed statically")
    device.shell("wm", "size", "1080x2400")
    device.shell("wm", "density", "360")
    device.shell("settings", "put", "system", "screen_off_timeout", "1800000")
    device.shell("settings", "put", "secure", "show_ime_with_hard_keyboard", "1")
    device.shell("wm", "dismiss-keyguard")
    device.launch()
    device.tap("助手")
    device.expect("命令助手")
    device.field("command-draft", "HostedAb9")
    device.tap("服务器")
    device.expect("PocketOps")
    passed("navigationAndIme", "servers and assistant opened; Android keyboard shown and hidden around text entry")

    ssh.start()
    route = f"tcp:{ssh.port}"
    run(device.adb, "reverse", route, route)
    device.tap("添加服务器")
    device.field("profile-name", PROFILE)
    device.field("profile-host", "127.0.0.1")
    device.field("profile-port", str(ssh.port), del_count=2)
    device.field("profile-account", ssh.account)
    device.tap("添加")
    device.expect("已添加服务器。请录入凭据后连接。")
    device.save_dialog(ssh.password)
    device.expect("请先设置安全的设备锁屏凭据。")
    output = device.shell("locksettings", "set-pin", PIN)
    require("Pin set" in output, "emulator did not provision its synthetic PIN")
    device.save_dialog(ssh.password)
    device.confirmation("initial-save")
    first_save = device.save_outcome()
    passed("credentialGeneration", "unsecured save denied; Android confirmation and production Keystore save succeeded")

    if adb_root:
        files = device.shell("ls", "-1", VAULT).splitlines()
        require(len(files) == 1 and re.fullmatch(r"[a-f0-9]{32}\.json", files[0]),
                "unexpected synthetic vault contents after save")
        path = f"{VAULT}/{files[0]}"
        _, first_row = inspect_row(device, path, ssh.password)
        require(device.shell("stat", "-c", "%u", path) == uid[1], "encrypted row is not owned by the app UID")
    if aliases_available:
        require(live_aliases(device, uid[1]) == [first_row["alias"]], "Android Keystore alias not bound to installed app UID")
        passed("aliasOwnership", "live Keystore2 APP alias is in the installed app UID namespace")
    else:
        print("aliasOwnership=NOT_RUN (Android guest does not expose rooted SQLite inspection)", file=report, flush=True)
    require(first_save == "complete", "first encrypted save succeeded but reported unexpected pending cleanup")

    device.tap("连接")
    device.expect("等待主机公钥核对")
    require(ssh.counts() == (0, 0, 0), "unknown host triggered SSH user authentication")
    calls = device.decryptions(debug)
    require(calls in (None, 0), "unknown host reached native decryption")
    if calls is not None:
        passed("unknownHostBeforeDecrypt", "native decrypt calls=0, OpenSSH userauth requests=0")
    else:
        print("unknownHostBeforeDecrypt=NOT_RUN (native marker available only in debuggable APKs; OpenSSH userauth requests=0)", file=report, flush=True)
    device.tap("核对主机公钥")
    device.field("host-public-key", " ".join(ssh.key))
    device.tap("我已通过独立渠道核对该端点")
    device.tap("保存信任")
    device.expect("主机公钥已保存，请重新连接。")

    device.tap("连接")
    device.confirmation("cancelled-unlock", cancel=True)
    device.expect("已取消设备授权。")
    require(ssh.counts()[1:] == (0, 0) and device.decryptions(debug) in (None, 0),
            "cancelled Android confirmation released a credential")
    passed("cancelledAuthorization", "cancelled PIN prompt prevented a password authentication attempt")
    if not debug:
        print("cancelledAuthorizationDecrypt=NOT_RUN (non-debuggable APK has no native decrypt marker)", file=report, flush=True)

    previous_pid = device.shell("pidof", PACKAGE)
    device.shell("am", "force-stop", PACKAGE)
    require(not device.shell("pidof", PACKAGE, check=False), "force-stop left the app process running")
    device.launch()
    require(device.shell("pidof", PACKAGE) != previous_pid, "application process did not restart")
    device.select_profile()
    device.tap("连接")
    device.confirmation("process-restart-unlock")
    wait_for(lambda: ssh.counts()[2] > 0, "approved PIN did not produce accepted OpenSSH authentication")
    require(ssh.counts()[1:] == (1, 1) and device.decryptions(debug) in (None, 1),
            "verified-host reconnect did not authenticate exactly once")
    passed("restartVaultReadback", "new process decrypted the saved credential and OpenSSH accepted it exactly once")
    device.expect("打开终端")
    passed("restartAndAuthorizedDecrypt", "new process and Android confirmation authenticated to the pinned SSH host")
    if debug:
        passed("nativeDecryptCount", "native decrypt calls=1 on verified-host authentication")

    terminal_acceptance(device, ssh, passed, report)
    # Sending the draft focuses the terminal again. xterm opens its input
    # connection, and the phone layout hides bottom navigation while IME shows.
    print("terminalNavigation=waiting-for-input-focus", file=report, flush=True)
    device.ime(True)
    device.keys("KEYCODE_BACK")
    device.ime(False)
    device.expect("远程终端")
    print("terminalNavigation=keyboard-dismissed", file=report, flush=True)
    device.tap("服务器")
    device.expect("PocketOps")
    print("terminalNavigation=servers-open", file=report, flush=True)
    device.tap("断开连接")
    device.expect("PocketOps")
    device.save_dialog(ssh.password)
    device.confirmation("rotate-credential")
    rotation_save = device.save_outcome()
    if adb_root:
        original, rotated = inspect_row(device, path, ssh.password)
        require(all(first_row[key] != rotated[key] for key in ("alias", "iv", "ciphertext")),
                "rotation reused the alias, nonce or ciphertext")
        if aliases_available and rotation_save == "complete":
            require(live_aliases(device, uid[1]) == [rotated["alias"]], "retired alias is still live after rotation")
        reconnect(device, ssh, debug)
        if rotation_save == "cleanup-pending":
            print("retiredAliasCleanup=PARTIAL (current encrypted credential remains usable; retry on next save or removal)",
                  file=report, flush=True)
        passed("credentialRotation", "a repeated save generated a distinct alias, 96-bit nonce and ciphertext")
        tampered = bytearray(base64.b64decode(rotated["ciphertext"]))
        tampered[-1] ^= 1
        rotated["ciphertext"] = base64.b64encode(tampered).decode()
        try:
            command = f"cat > {shlex.quote(path)}"
            run(device.adb, "shell", "-T", command, data=json.dumps(rotated).encode())
            blocked_read(device, ssh, debug, expected_calls=1)
        finally:
            run(device.adb, "shell", "-T", command, data=original.encode())
        reconnect(device, ssh, debug)
        passed("gcmTagCorruption", "one altered tag byte blocked decryption and password authentication")
    else:
        print("credentialRotation=PARTIAL (second authorized save succeeded; nonce and alias inspection NOT_RUN)", file=report, flush=True)
        print("gcmTagCorruption=NOT_RUN (Android guest does not expose rooted vault inspection)", file=report, flush=True)

    output = device.shell("locksettings", "clear", "--old", PIN)
    require("Lock credential cleared" in output, "emulator did not clear its synthetic PIN")
    device.tap("连接")
    device.expect("请设置安全的设备锁屏凭据。")
    output = device.shell("locksettings", "set-pin", PIN)
    require("Pin set" in output, "emulator did not restore its synthetic PIN")
    blocked_read(device, ssh, debug, expected_calls=1)
    passed("oldCredentialAfterLockReset", "after the device PIN was cleared and restored, the old credential did not authenticate")
    print("keyInvalidationCause=NOT_VERIFIED (the UI error does not distinguish permanent key invalidation from other read failures)", file=report, flush=True)

    auth_before, decrypt_before = ssh.counts(), device.decryptions(debug)
    ssh.rotate_host()
    device.tap("连接")
    device.expect("主机公钥变更，连接已阻止")
    require(ssh.counts() == auth_before and device.decryptions(debug) == decrypt_before,
            "changed host reached authentication or native decryption")
    evidence = "OpenSSH userauth requests=0 after host-key rotation"
    if debug:
        evidence += ", native decrypt calls=0"
    passed("changedHostBlocked", evidence)

    device.save_dialog(ssh.password)
    device.confirmation("re-enroll-before-delete")
    replacement_save = device.save_outcome()
    if aliases_available:
        _, replacement = inspect_row(device, path, ssh.password)
        aliases = live_aliases(device, uid[1])
        require(replacement["alias"] in aliases, "newly enrolled alias was not live before deletion")
        if replacement_save == "complete":
            require(aliases == [replacement["alias"]], "retired alias remains after successful cleanup")
    device.tap("profile-actions")
    device.tap("移除服务器和凭据")
    device.tap("移除")
    device.expect("已移除本地连接配置及凭据。")
    if adb_root:
        require(not device.shell("find", VAULT, "-type", "f"), "encrypted row remains after deletion")
    if aliases_available:
        require(not live_aliases(device, uid[1]), "Android Keystore alias remains live after deletion")
    evidence = "production UI confirmed completed removal"
    if adb_root:
        evidence += ", encrypted file absent"
    if aliases_available:
        evidence += ", previously live app alias absent"
    passed("credentialDeletion", evidence)
    print("deviceAcceptanceCoverage=PARTIAL (permanent key invalidation cause is not independently observed)", file=report, flush=True)
    print("physicalHardwareBackedKeystore=NOT_VERIFIED (no physical KeyMint attestation)", file=report, flush=True)
    print("physicalChineseImeAndKeyboard=NOT_VERIFIED", file=report, flush=True)
    if adb_root and aliases_available:
        print("hostedCore=VERIFIED", file=report, flush=True)
    else:
        print("hostedCore=PARTIAL (vault or Keystore2 inspection unavailable)", file=report, flush=True)
    if debug:
        print("nativeDecryptObservation=VERIFIED", file=report, flush=True)
    else:
        print("nativeDecryptObservation=REQUIRES_SAME_COMMIT_DEBUG", file=report, flush=True)
    return adb_root and aliases_available and debug


def reconnect(device, ssh, debug):
    accepted = ssh.counts()[2]
    before_calls = device.decryptions(debug)
    device.tap("连接")
    device.confirmation("reconnect-unlock")
    device.expect("打开终端")
    require(ssh.counts()[2] == accepted + 1, "expected the current vault record to authenticate")
    if debug:
        require(device.decryptions(debug) == before_calls + 1, "unexpected native decrypt count for authorized read")
    device.tap("断开连接")


def blocked_read(device, ssh, debug, *, expected_calls):
    before_auth = ssh.counts()[1:]
    before_calls = device.decryptions(debug)
    device.tap("连接")
    device.confirmation("unusable-credential")
    device.expect("凭据无法读取或私钥格式不受支持，请重新录入。")
    after_calls = device.decryptions(debug)
    require(ssh.counts()[1:] == before_auth, "unavailable vault credential reached password authentication")
    if before_calls is not None:
        require(after_calls - before_calls == expected_calls, "unexpected native decrypt count for denied read")


def terminal_acceptance(device, ssh, passed, report):
    device.tap("打开终端")
    device.expect("远程终端")
    device.tap("新建终端")
    device.tap("中文草稿")
    resize_count = ssh.log.read_text().count("window-change")
    device.tap("terminal-draft")
    device.ime(True)
    marker = "HostedClipboard7"
    device.text("HostedClipboar7")
    device.expect_draft("HostedClipboar7", "initial-entry")
    device.keys("KEYCODE_DPAD_LEFT")
    device.text("d")
    device.expect_draft(marker, "cursor-edit")
    device.long_press_start_of_editor("terminal-draft")
    device.tap("复制")
    print("terminalClipboard=copy-action-invoked", file=report, flush=True)
    device.tap("terminal-draft")
    device.ime(True)
    device.keys("KEYCODE_MOVE_END", *(["KEYCODE_DEL"] * len(marker)))
    device.keys("KEYCODE_BACK")
    device.ime(False)
    device.tap("粘贴到草稿")

    outcomes = {
        "已放入中文草稿。检查后可发送文本。": "staged",
        "剪贴板中没有可粘贴的文本。": "empty",
        "暂时无法读取剪贴板，请重试。": "unavailable",
        "草稿已修改，请重新粘贴。": "draft-changed",
        "终端已切换或关闭，请重新粘贴。": "terminal-changed",
        "请先完成输入法选字，再粘贴。": "composing",
        "粘贴只接受无控制字符的单行文本，草稿最多 2,048 个 UTF-16 代码单元。": "rejected",
    }

    def paste_outcome():
        for node in device.nodes():
            labels = (node.get("text", "") + "\n" + node.get("content-desc", "")).splitlines()
            for text in labels:
                if text.strip() in outcomes:
                    return outcomes[text.strip()]
        return None

    outcome = wait_for(paste_outcome, "terminal clipboard action did not report a result")
    print(f"terminalClipboard={outcome}", file=report, flush=True)
    require(outcome == "staged", "terminal clipboard did not stage the text")
    device.expect_draft(marker, "clipboard-readback")
    require(not ssh.received.exists() or not ssh.received.read_bytes(), "paste reached PTY before explicit send")
    device.tap("发送文本")
    wait_for(lambda: ssh.received.exists() and ssh.received.read_bytes() == marker.encode(),
             "PTY did not receive exactly the reviewed draft bytes")
    wait_for(lambda: ssh.log.read_text().count("window-change") > resize_count,
             "OpenSSH did not observe terminal resize")
    passed("terminalImeClipboardAndResize", "terminal keyboard, cursor edit, reviewed clipboard paste, exact ASCII PTY bytes and OpenSSH resize request")
    print("hostedChineseCompositionAndUtf8=NOT_RUN (adb key injection covers ASCII only)", file=report, flush=True)


def main():
    require(os.environ.get("GITHUB_ACTIONS") == "true" and os.environ.get("RUNNER_OS") == "Linux"
            and os.environ.get("ANDROID_SERIAL") == "emulator-5554", "expected the hosted disposable emulator")
    with Path(sys.argv[2]).open("a") as report, tempfile.TemporaryDirectory(prefix="pocketops-device-", dir="/tmp") as directory:
        device = Device(sys.argv[1], report)
        require(device.shell("getprop", "ro.kernel.qemu") == "1", "expected a virtual Android device")
        ssh = LoopbackSsh(Path(directory))
        try:
            mandatory_complete = acceptance(device, ssh, report)
        except AcceptanceError as error:
            print(f"deviceAcceptance=FAILED ({error})", file=report, flush=True)
            print("hostedMandatory=BLOCKED", file=report, flush=True)
            if ssh.log.is_file():
                requests, passwords, accepted = ssh.counts()
                print(f"credentialSshCounts=userauth:{requests} password:{passwords} accepted:{accepted}",
                      file=report, flush=True)
            try:
                device.report_credential_failure()
            except (AcceptanceError, subprocess.TimeoutExpired):
                print("credentialDiagnostics=unavailable", file=report, flush=True)
            return 1
        except (OSError, ValueError, KeyError, IndexError, NameError, TypeError, subprocess.TimeoutExpired) as error:
            # Error objects can contain UI inputs. Publish only the exception type.
            print(f"deviceAcceptance=FAILED ({type(error).__name__})", file=report)
            print("hostedMandatory=BLOCKED", file=report)
            return 1
        finally:
            run(device.adb, "shell", "am force-stop " + PACKAGE, check=False)
            run(device.adb, "reverse", "--remove", f"tcp:{ssh.port}", check=False)
            ssh.close()
        print("deviceAcceptance=CHECKS_PASSED (see individual coverage and NOT_RUN entries)", file=report)
        if mandatory_complete:
            print("hostedMandatory=VERIFIED", file=report)
        else:
            print("hostedMandatory=REQUIRES_SAME_COMMIT_DEBUG", file=report)
        return 0


if __name__ == "__main__":
    raise SystemExit(main())
