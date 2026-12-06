# APK 源与网络

> 两平台源策略、换源实现、索引指纹与失效判断的公共规则见 [APK 源与网络（共享）](../common/mirrors.md)。

本镜像的差异：基座（本仓库 Alpine 镜像）已经把 CNB 侧的源换成腾讯云，Chromium 的 CNB Dockerfile 仍重复一次同样的 `sed`，保证不依赖私有仓库的本地构建也走镜像站；GitHub 侧沿用官方源。`chromium` 在 `community`，基座自带的 `repositories` 已包含该仓库，不需要额外加源。

## 相关文档

- [APK 源与网络（共享）](../common/mirrors.md)
- [Dockerfile 解析](dockerfile.md)
- [缓存实现](../cache-implementation.md)
