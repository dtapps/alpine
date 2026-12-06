# APK 源与网络

> 两平台源策略、换源实现、索引指纹与失效判断的公共规则见 [APK 源与网络（共享）](../common/mirrors.md)。

本镜像的差异只有一处：CNB 侧在 `apk add` 的**同一层**里把 `dl-cdn.alpinelinux.org` 换成 `mirrors.cloud.tencent.com`，因为装包读的是本层的 `/etc/apk/repositories`；GitHub 侧不改源。`main` + `community` 都在基座自带的 `repositories` 里，不需要额外 `echo` 源。

`APK_INDEX_DIGEST` 按实际使用的源计算：CNB 在已换源的基座容器里算，GitHub 在官方源容器里算，两边各自独立，不跨平台比对。

## 相关文档

- [APK 源与网络（共享）](../common/mirrors.md)
- [Dockerfile 解析](dockerfile.md)
- [缓存实现](../cache-implementation.md)
