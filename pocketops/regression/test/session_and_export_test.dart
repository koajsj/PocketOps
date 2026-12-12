import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pocketops_candidate/commands/command_assistant_page.dart';
import 'package:pocketops_candidate/main.dart';
import 'package:pocketops_candidate/ssh/workspace.dart';

class _Session extends Fake implements VerifiedConnection {
  final ended = Completer<void>();
  final completion = Completer<BashCompletion>();
  bool cancelled = false;
  int revocations = 0;

  @override
  Future<void> get closed => ended.future;

  @override
  bool get isActive => !ended.isCompleted;

  @override
  void revokeApproval() => revocations++;

  @override
  Future<BashCompletion> completeBash(
    String prefix, {
    required bool path,
    required Future<void> cancel,
  }) {
    cancel.then((_) => cancelled = true);
    return completion.future;
  }
}

void main() {
  testWidgets('断线清空命令，旧补全不能影响下一代请求', (tester) async {
    Future<void> show(_Session? session) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: CommandAssistantPage(connection: session)),
        ),
      );
      await tester.pumpAndSettle();
    }

    final draft = find.byType(TextField).first;
    String text() => tester.widget<TextField>(draft).controller!.text;
    final first = _Session();
    await show(first);
    await tester.enterText(draft, 'df');
    await tester.pump();
    await tester.tap(find.text('Bash 补全'));
    await tester.pump();
    final revocations = first.revocations;
    first.ended.complete();
    await tester.pumpAndSettle();
    expect(text(), isEmpty);
    expect(first.revocations, greaterThan(revocations));
    expect(first.cancelled, isTrue);
    expect(find.text('取消补全'), findsNothing);

    await show(null);
    await tester.enterText(draft, 'du');
    final second = _Session();
    await show(second);
    expect(text(), 'du');
    await tester.enterText(draft, 'du');
    await tester.pump();
    await tester.tap(find.text('Bash 补全'));
    await tester.pump();
    first.completion.complete(
      const BashCompletion(CompletionStatus.candidates, ['df-old']),
    );
    await tester.pump();
    expect(find.text('df-old'), findsNothing);
    expect(find.text('取消补全'), findsOneWidget);
    second.completion.complete(
      const BashCompletion(CompletionStatus.candidates, ['du-new']),
    );
    await tester.pumpAndSettle();
    expect(find.text('du-new'), findsOneWidget);

    await show(_Session());
    expect(text(), isEmpty);
    expect(find.text('du-new'), findsNothing);
    await tester.enterText(draft, 'pwd');
    second.ended.complete();
    await tester.pumpAndSettle();
    expect(text(), 'pwd');
  });

  testWidgets('导出取消、失败、未知和成功都结束忙碌状态', (tester) async {
    const channel = MethodChannel('dev.pocketops.candidate/local');
    final messenger = tester.binding.defaultBinaryMessenger;
    final replies = <Object?>[
      null,
      PlatformException(code: 'export_not_created'),
      PlatformException(code: 'export_unknown'),
      PlatformException(code: 'export_busy'),
      true,
    ];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'load') {
        return jsonEncode({
          'version': 1,
          'trust': [],
          'profiles': [
            {
              'id': '0123456789abcdef0123456789abcdef',
              'name': '本地样例',
              'group': '',
              'host': 'example.invalid',
              'port': 22,
              'username': 'demo',
              'kind': 'password',
            },
          ],
        });
      }
      expect(call.method, 'exportProfiles');
      final reply = replies.removeAt(0);
      if (reply is PlatformException) throw reply;
      return reply;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await tester.pumpWidget(const PocketOpsCandidate());
    await tester.pumpAndSettle();
    for (final message in [
      null,
      '未创建导出文件，目录不可写或响应超时。',
      '导出结果未知，请检查所选目录',
      '上次导出仍在等待系统返回，请稍后重试。',
      '已导出并校验配置文件。若存在同名文件，新文件可能带有后缀。',
    ]) {
      final export = find.text('导出配置');
      await tester.ensureVisible(export);
      await tester.tap(export);
      await tester.pump();
      // A progress indicator animates while the directory picker is pending.
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text('选择本地目录'));
      await tester.pumpAndSettle();
      expect(find.byType(LinearProgressIndicator), findsNothing);
      if (message == null) {
        expect(find.textContaining('已导出'), findsNothing);
      } else {
        expect(find.text(message), findsOneWidget);
      }
    }
    expect(replies, isEmpty);
  });
}
