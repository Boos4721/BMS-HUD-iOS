# 上游来源与同步

## Android 基线

- 原项目：coco-web/BMS-HUD-Android。
- 本地移植参考提交：3d88a133b6a6870679e99b4e7a0274d7671f2d2e。
- Android LICENSE 与本仓库 LICENSE 均保留：Copyright (c) 2026 BMS-HUD contributors，MIT License。
- 电池、控制器、骑行识别、历史备份和坐标转换按原项目行为移植；Swift 代码和测试维护于 Sources/BMSCore 与 Tests/BMSCoreTests。

## 甲胄与凌博参考

- 协议行为参考：Mark-IDE/CarOS-HeadUnit。
- 用户提供的提交：5701b5207fe9b40f6c1843fcf3b5a8c346bc2a4a。
- 2026-12-16 通过 git ls-remote 核实 main 和 HEAD 仍指向该提交。
- CarOS 为独立上游项目；本仓库维持 MIT 许可，不引入其 GPL 源文件。根据消息格式、字段语义和可观察行为独立编写解析与合成测试；后续适配也应记录来源。
- 上游当前缩放信息不能代替甲胄的型号/固件实车标定。

## 发布前检查

```sh
git ls-remote https://github.com/Mark-IDE/CarOS-HeadUnit.git HEAD refs/heads/main
```

如果 SHA 变化，先记录变更日期、涉及协议和证据，再实现独立测试与 Swift 修改。共享核心的修复应使用单独提交同步 main、android-ui，两个分支都构建后再发布。不要把未验证的字段缩放直接设为可信。
