import 'package:flutter/services.dart';
import 'package:pinned_shortcut/pinned_shortcut.dart';
import 'package:printing/printing.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:share_plus/share_plus.dart';

import 'package:yata/core/logging/app_logger.dart';

part 'list_actions_service.g.dart';

final _log = appLogFor('ListActionsService');

const String _kWidgetLaunchAction = 'es.antonborri.home_widget.action.LAUNCH';

enum ShortcutPinResult() {
  requested,
  updated,
}

String shortcutIdForList(String? accountId, String listId) =>
    '${accountId ?? 'local'}|$listId';

String _shortcutIconNameForSmartType(String? smartType) => switch (smartType) {
  'myDay' => 'ic_widget_list_my_day',
  'important' => 'ic_widget_list_important',
  'planned' => 'ic_widget_list_planned',
  'all' => 'ic_widget_list_all',
  'completed' => 'ic_widget_list_completed',
  'tasks' => 'ic_widget_list_tasks',
  _ => 'ic_widget_list_default',
};

/// Bridges list-level platform actions: Share (via `share_plus`), Print (via
/// `printing`), and Homescreen Shortcut (via local `pinned_shortcut` plugin).
class const ListActionsService() {
  static const PinnedShortcutClient _shortcutClient = PinnedShortcutClient();

  Future<bool> isPrintSupported() async {
    try {
      final info = await Printing.info();
      // `printing`'s Android plugin omits `canConvertHtml` from `printingInfo()`,
      // leaving `info.canConvertHtml == false` even though `convertHtml` works.
      return info.canPrint;
    } on MissingPluginException {
      return false;
    } on Object catch (e) {
      _log.warning('isPrintSupported failed: $e');
      return false;
    }
  }

  Future<bool> isShortcutSupported() => _shortcutClient.isSupported();

  Future<bool> isShortcutPinned(String shortcutId) =>
      _shortcutClient.isPinned(shortcutId);

  Future<ShortcutPinResult?> pinOrUpdateShortcut({
    required String shortcutId,
    required String listId,
    required String label,
    required int colorArgb,
    String? smartType,
    String? emoji,
  }) async {
    final launchUri = Uri(
      scheme: 'yata',
      host: 'widget',
      path: '/open_list',
      queryParameters: <String, String>{'listId': listId},
    ).toString();
    final result = await _shortcutClient.pinOrUpdate(
      shortcutId: shortcutId,
      label: label,
      launchUri: launchUri,
      launchAction: _kWidgetLaunchAction,
      colorArgb: colorArgb,
      emoji: emoji,
      iconName: _shortcutIconNameForSmartType(smartType),
    );
    return switch (result) {
      PinnedShortcutResult.updated => ShortcutPinResult.updated,
      PinnedShortcutResult.requested => ShortcutPinResult.requested,
      null => null,
    };
  }

  Future<bool> shareText({
    required String subject,
    required String text,
  }) async {
    if (text.isEmpty) return false;
    try {
      await SharePlus.instance.share(
        ShareParams(text: text, subject: subject.isEmpty ? null : subject),
      );
      return true;
    } on MissingPluginException {
      return false;
    } on Object catch (e) {
      _log.warning('shareText failed: $e');
      return false;
    }
  }

  Future<bool> printHtml({
    required String jobName,
    required String html,
  }) async {
    try {
      final info = await Printing.info();
      if (!info.canPrint) return false;
      await Printing.layoutPdf(
        name: jobName,
        // Native WebView HTML->PDF preserves system CJK and emoji fonts
        // without bundling large font assets into the app.
        onLayout: (format) =>
            // ignore: deprecated_member_use
            Printing.convertHtml(format: format, html: html),
      );
      return true;
    } on MissingPluginException {
      return false;
    } on Object catch (e) {
      _log.warning('printHtml failed: $e');
      return false;
    }
  }
}

@Riverpod(keepAlive: true)
ListActionsService listActionsService(Ref ref) => const ListActionsService();

@Riverpod(keepAlive: true)
Future<bool> listPrintSupported(Ref ref) =>
    ref.watch(listActionsServiceProvider).isPrintSupported();

@Riverpod(keepAlive: true)
Future<bool> shortcutSupported(Ref ref) =>
    ref.watch(listActionsServiceProvider).isShortcutSupported();

@riverpod
Future<bool> shortcutPinned(Ref ref, String shortcutId) async {
  final supported = await ref.watch(shortcutSupportedProvider.future);
  if (!supported) return false;
  return ref.watch(listActionsServiceProvider).isShortcutPinned(shortcutId);
}
