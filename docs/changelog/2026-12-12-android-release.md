# Android 发行构建注册器

Android Release 构建改为由 Flutter 按发行模式更新插件注册器。`--no-pub` 会跳过此步骤，可能沿用先前开发模式的注册器，导致 `compileReleaseJavaWithJavac` 引用发行版已排除的 `integration_test` 原生类。

保留集成测试依赖与锁文件，不清理全部构建缓存；Android 工作流同步采用正常的 Release 生成流程。开发与打包入口见[开发指南](../development.md)。

本地三个 ABI 的 Release 构建通过，APK 签名、包名、版本及 ABI 校验通过；未进行实体 Android 设备安装测试。
