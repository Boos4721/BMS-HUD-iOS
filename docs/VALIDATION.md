# 验证记录

最后更新：2026-12-16。此记录区分自动化验证、模拟器界面检查和仍需硬件完成的验收。协议单元测试证明样本帧的解析行为，不代表对应设备已通过实车认证。

## 自动化检查

| 检查 | 结果 |
|---|---|
| swift test --enable-code-coverage | 60 项通过；核心行覆盖率 75.18%（2938/3908），低于 80% 目标 |
| BMS-HUD Debug 模拟器构建 | 通过，Xcode 26.3 / Swift 6.2.4 |
| BMS-HUD Release 模拟器构建 | 通过 |
| BMS-HUD-Classic Debug/Release 构建 | 均通过 |
| BMS-HUD iPhone 集成冒烟测试 | 通过 1 项 |

覆盖率来自 .build/arm64-apple-macosx/debug/codecov/BMSCore.json，仅统计 Sources/BMSCore。Swift Testing 的额外导出行会使全报告总覆盖率高于核心库覆盖率。

## 模拟器检查

本机 iOS 26.2 SDK、iOS 26.3 模拟器运行时。iPhone 17 Pro Max 上的集成冒烟测试通过；iPad Pro 11-inch (M5) 已安装并启动应用，检查了中文看板和动态演示仪表，侧边栏与指标卡能正常显示。诊断页、常亮设置和退出演示流程尚未逐项人工检查。模拟器不能验证 BLE、GPS 运动表现或后台运行。

## 实车验收待办

- 甲胄各型号/固件：发现、GATT 特征、四阶段握手、遥测中断恢复与原始字段记录。
- 用参考仪表校准电压、电流、转速和温度；完成前保持未标定状态。
- 单控制器 GPS 骑行、BMS 与控制器双连、单路断开、历史去重和重启恢复。
- 前后台切换、锁屏、系统蓝牙恢复和 Android V1 历史导入导出。
- 剩余 11 类电池及 15 类控制器的实体设备兼容性。

实车结果按日期、设备型号/固件、iPhone/iOS、通道、握手与重连表现登记在 [COMPATIBILITY.md](COMPATIBILITY.md)；甲胄操作步骤见 [JIAZHOU-VALIDATION.md](JIAZHOU-VALIDATION.md)。分享诊断前删除密码、设备 UUID 和轨迹。
