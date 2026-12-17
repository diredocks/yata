import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:open_file/open_file.dart';
import 'package:result_dart/result_dart.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:yata/core/error/app_error.dart';
import 'package:yata/core/logging/app_logger.dart';
import 'package:yata/core/result/app_result.dart';
import 'package:yata/features/accounts/state/account_provider.dart';
import 'package:yata/shared/data/attachments/attachment_storage.dart';
import 'package:yata/shared/models/account.dart';
import 'package:yata/shared/models/task_item.dart';
import 'package:yata/features/sync/data/microsoft/microsoft_todo_api.dart';
import 'package:yata/features/sync/state/sync_provider.dart';

part 'attachment_service.g.dart';

final _log = appLogFor('Attachments');

@Riverpod(keepAlive: true)
AttachmentService attachmentService(Ref ref) {
  final storage = ref.watch(attachmentStorageProvider);
  final account = ref.watch(
    accountProvider.select(
      (s) => (
        id: s.activeAccountId ?? 'default',
        isMicrosoft: s.activeAccount is MicrosoftAccount,
      ),
    ),
  );
  final todoApi = ref.watch(microsoftTodoApiProvider);
  return AttachmentService(
    storage: storage,
    accountId: account.id,
    isMicrosoftAccount: account.isMicrosoft,
    todoApi: todoApi,
  );
}

class AttachmentService {
  AttachmentService({
    required this._storage,
    required this._accountId,
    required this._isMicrosoftAccount,
    this._todoApi,
    Future<OpenResult> Function(String filePath, {String? type})? openFileFn,
    Future<bool> Function(Uri uri)? launchUrlFn,
  }) : _openFileFn = openFileFn ?? _defaultOpenFile,
       _launchUrlFn = launchUrlFn ?? _defaultLaunchUrl;

  final AttachmentStorage _storage;
  final String _accountId;
  final bool _isMicrosoftAccount;
  final MicrosoftTodoApi? _todoApi;
  final Future<OpenResult> Function(String filePath, {String? type})
  _openFileFn;
  final Future<bool> Function(Uri uri) _launchUrlFn;

  static Future<OpenResult> _defaultOpenFile(String filePath, {String? type}) {
    return OpenFile.open(filePath, type: type);
  }

  static Future<bool> _defaultLaunchUrl(Uri uri) {
    return launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  /// Copies [sourcePath] into app-private per-account attachment storage and
  /// returns the stored path and byte size.
  Future<({String localPath, int size})> stageLocalFile({
    required String attachmentId,
    required String sourcePath,
    required String fileName,
  }) {
    return _storage.stageLocalFile(
      accountId: _accountId,
      attachmentId: attachmentId,
      sourcePath: sourcePath,
      fileName: fileName,
    );
  }

  /// Writes [bytes] into app-private per-account attachment storage and returns
  /// the path.
  Future<String> saveAttachmentBytes({
    required String attachmentId,
    required String fileName,
    required Uint8List bytes,
  }) {
    return _storage.saveBytes(
      accountId: _accountId,
      attachmentId: attachmentId,
      fileName: fileName,
      bytes: bytes,
    );
  }

  /// Downloads a remote attachment using the active Microsoft account context
  /// and saves it to local cache.
  AsyncAppResult<String> downloadAttachment(TaskAttachment attachment) async {
    final webLink = attachment.webLink;
    if (webLink == null || webLink.trim().isEmpty) {
      return const Failure(
        AppError.unknown(message: 'Attachment has no download URL'),
      );
    }
    if (!_isMicrosoftAccount || _todoApi == null) {
      return const Failure(
        AppError.auth(
          message: 'No active Microsoft account for attachment download',
        ),
      );
    }
    final bytesResult = await _todoApi.downloadAttachment(webLink);
    if (bytesResult.isError()) {
      return Failure(bytesResult.exceptionOrNull()!);
    }
    final bytes = bytesResult.getOrThrow();
    final savedPath = await saveAttachmentBytes(
      attachmentId: attachment.id,
      fileName: attachment.displayName,
      bytes: bytes,
    );
    return Success(savedPath);
  }

  /// Opens a local file using `open_file` or a web link using `url_launcher`.
  Future<AppResult<Unit>> openAttachment(TaskAttachment attachment) async {
    if (attachment.isLinkOnly && attachment.webLink != null) {
      final uri = Uri.tryParse(attachment.webLink!);
      if (uri != null) {
        final launched = await _launchUrlFn(uri);
        if (launched) return const Success(unit);
      }
      return const Failure(AppError.unknown(message: 'Failed to open link'));
    }

    final localPath = attachment.localPath;
    if (localPath == null ||
        localPath.isEmpty ||
        !await File(localPath).exists()) {
      return const Failure(
        AppError.unknown(message: 'Attachment is not cached locally'),
      );
    }

    final result = await _openFileFn(localPath, type: attachment.contentType);
    if (result.type == ResultType.done) {
      return const Success(unit);
    }
    _log.warning('OpenFile failed: ${result.type} ${result.message}');
    return Failure(
      AppError.unknown(
        message: result.message.isNotEmpty
            ? result.message
            : 'Unable to open file (${result.type.name})',
      ),
    );
  }
}
