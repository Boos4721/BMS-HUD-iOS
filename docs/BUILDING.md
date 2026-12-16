# 编译与签名

## 开发环境

本次使用 Xcode 26.3、Swift 6.2.4。App 和共享模块采用 Swift 6 语言模式，部署目标为 iOS 17，设备类型为 iPhone、iPad。工程依赖仅为本地 Swift Package BMSCore。

```sh
xcodebuild -version
swift --version
swift test --enable-code-coverage
```

仓库包含生成后的 Xcode 工程，可以直接打开。只有修改目标、文件列表或编译设置后才需要重新生成：

```sh
brew install xcodegen
xcodegen generate
open BMS-HUD.xcodeproj
```

project.yml 是工程配置来源；生成前保留手动签名设置的本地副本。不要把个人开发证书、描述文件或团队凭据提交到仓库。

## 两个应用目标

| Scheme | 名称 | Bundle ID |
|---|---|---|
| BMS-HUD | BMS-HUD | com.boos4721.bmshud |
| BMS-HUD-Classic | BMS-HUD Classic | com.boos4721.bmshud.classic |

在 Xcode 中选择目标、Signing & Capabilities → Team，再选择连接的设备并运行。两个 Bundle ID 都需要有效签名。模拟器编译不需要开发团队。

## 编译与测试命令

先用 xcrun simctl list devices available 获取本机模拟器名称；以下以 iPhone 17 Pro Max 为例：

```sh
xcodebuild -project BMS-HUD.xcodeproj -scheme BMS-HUD \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro Max' test
xcodebuild -project BMS-HUD.xcodeproj -scheme BMS-HUD-Classic \
  -destination 'generic/platform=iOS Simulator' build
xcodebuild -project BMS-HUD.xcodeproj -scheme BMS-HUD \
  -configuration Release -destination 'generic/platform=iOS Simulator' build
xcodebuild -project BMS-HUD.xcodeproj -scheme BMS-HUD-Classic \
  -configuration Release -destination 'generic/platform=iOS Simulator' build
```

Swift Package 测试覆盖纯协议、骑行算法与 Android 备份兼容性。AppTests 测试应用集成；模拟器不会验证 CoreBluetooth 与车辆之间的连接。

## 数据与权限

两个应用分别保存 UserDefaults、SwiftData 和 Keychain 数据。需要跨版本交换历史时使用设置页的导入、导出。后台定位仅在骑行记录期间启用，蓝牙后台恢复由系统调度；前台轮询周期不能直接视作后台保证。
