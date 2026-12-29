# 决策记录

仅记录影响后续架构取舍的重要决定，不为单次修复建文档。

| 记录 | 当前选择 |
| --- | --- |
| [0001](0001-relay-storage.md) | 保留 `relay.db`，隔离 Messages 读取与设备 API |
| [0002](0002-device-credentials.md) | 短期邀请换独立设备凭据，设备连接使用 TLS |
| [0003](0003-native-clients.md) | 共用 micaGO 协议，各端使用原生能力 |
| [0004](0004-delta-change-sequence.md) | Delta 使用事务内更新的 relay 变更序号 |
| [0005](0005-unifiedpush.md) | Android 增加可选 UnifiedPush（Web Push 加密），保留 Firebase |

新记录简明说明背景、选择、代价与替代方案。变更既有决定时新增记录，并将旧记录标记为“已被 NNNN 替代”。
