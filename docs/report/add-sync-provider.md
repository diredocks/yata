# How to：添加新的同步供应商

## 一、首次准备（接第 2 个供应商时做一次）

1. 抽出 `SyncBackend` 接口（`push` / `pull` / 可选 `connectRealtime` / `downloadAttachment`）和 `SyncCapabilities` 能力位，把微软实现包成 `MicrosoftSyncBackend`。
2. 把 `SyncCoordinator`、`SyncStore`、`background_sync_entrypoint.dart` 改为依赖 `SyncBackend`。
3. 用 `Account.supportsSync` / `capabilities` 替代散落的 `isMicrosoft` 判断，Outbox 按能力决定是否入队。
4. 凭证存储改按 `accountId` 存加密 JSON（兼容旧 key），新增通用游标 KV 表 `SyncCursorRecords`。

## 二、接入一个新供应商

1. 在 `lib/shared/models/account.dart` 新增 `Account.<provider>` 分支并声明 `capabilities`。
2. 在 `lib/features/accounts/data/auth/` 实现登录与凭证读写。
3. 在 `lib/features/sync/data/<provider>/` 实现 API、实体映射和 `<Provider>SyncBackend`（私有字段放 `providerMeta`，游标写 `SyncCursorRecords`）。
4. 在 `landing_screen.dart` 添加登录入口，并按编译器提示补齐 `Account` 相关的 `switch` 分支。
5. 在 `test/features/sync/` 补充 Fake API 与映射测试。
