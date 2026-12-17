# `lib/` 结构调查报告

调查范围：`lib/` 全部非生成代码（约 35,500 行）
状态：仅调查，未修改任何源码
基线：`dart analyze lib` 0 warning

## 概述

整体代码质量较高：Riverpod 3 codegen + freezed + drift + result_dart 用法规范，
目录划分清晰，同步与状态层有测试覆盖。`lib/` 的体量主要来自应用固有复杂度
（离线优先同步、MS To Do / Substrate 协议兼容、多平台通知/Widget/认证、
复杂任务列表交互）。

调查发现的问题如下，按影响面排序。

| 优先级 | 问题 | 体量 |
|---|---|---|
| P1 | result_dart 样板与 `getOrThrow` 混用 | 零散 |

---

## P1. result_dart 样板与 `getOrThrow`

- `if (res.isError()) return Failure(res.exceptionOrNull()!);`：12 处
- `getOrNull()!`：16 处
- `getOrThrow()`：8 处，部分位于 UI 异步流程
  （如 `detail_view_screen.dart` 的附件操作），失败时会抛异常而非走错误 UI。

错误处理风格不统一：多数路径使用 Result 分支，少数路径使用 `getOrThrow()`
直接把失败转成异常。
