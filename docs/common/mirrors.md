# APK 源与网络（全仓库共用）

> 三个镜像、两个平台共用同一套源策略：CNB 用腾讯云镜像，GitHub 直连官方源。镜像层不引入任何第三方二进制，所有包都来自 Alpine 官方仓库及其镜像。

## 两平台的源

| 平台           | `/etc/apk/repositories` 指向                                           | 谁改                         |
|----------------|------------------------------------------------------------------------|------------------------------|
| CNB            | `https://mirrors.cloud.tencent.com/alpine/...`（`main` + `community`） | Dockerfile 里的 `sed` 换源段 |
| GitHub Actions | `https://dl-cdn.alpinelinux.org/alpine/...`（原样）                    | 不改，沿用基座自带           |

CNB 侧的替换就一行：

```sh
sed -i 's@dl-cdn.alpinelinux.org@mirrors.cloud.tencent.com@g' /etc/apk/repositories
```

三个 CNB Dockerfile（alpine / chromium / firefox）都在自己的 `RUN` 里执行这一行：浏览器镜像虽然继承了基座的 `repositories`，但仍重复一次，保证「不依赖私有仓库的本地构建」也能换源。GitHub 侧三个 Dockerfile 都不换源。

## 为什么按平台分开

- **CNB** 的 Runner 在境内，直连 `dl-cdn.alpinelinux.org` 的延迟与丢包都明显高于腾讯云镜像；腾讯云同时提供 `main` 与 `community`，与官方路径结构一致，`sed` 只换主机名、不动路径。
- **GitHub** 的 hosted runner 在境外，直连官方 CDN 最快；换到境内镜像反而绕路，而且境外出口访问境内镜像并不稳定。

两边都不是「为了统一而统一」：源是构建速度与成功率的函数，平台不同就分开写。

## community 仓库

`chromium`、`firefox` 都在 **community**，`drill`（`bind-tools` 的替代）等排障工具也在。Alpine 官方默认的 `/etc/apk/repositories` 已含 `community`，因此：

- 不需要额外 `echo` 一行源；
- 换源时 `sed` 对两行同时生效，路径与主机一起替换；
- 冒烟断言里会检查 `/etc/apk/repositories` 恰好 2 行，换行被写坏会直接失败。

## APK 索引指纹与缓存

`APK_INDEX_DIGEST` 是装包层的缓存击穿点，必须在**实际使用的源**上计算：

```sh
docker run --rm --platform linux/amd64 "<基座>:<版本>@<digest>" \
  sh -eu -c 'apk update >/dev/null 2>&1; cat /var/cache/apk/APKINDEX.* | sha256sum | cut -d" " -f1'
```

CNB 侧基座里的 `repositories` 已被换成腾讯云，算出的指纹与装包层读到的索引一致；GitHub 侧基座保持官方源，指纹也按官方源算。两边各自算各自的，不要跨平台比对指纹。

| 情况             | 缓存键 | 结果                              |
|------------------|--------|-----------------------------------|
| 上游仓库没变化   | 不变   | 装包层命中，省掉下载与解包        |
| 任意包升级       | 变了   | 装包层重跑，`apk add` 拿到新包    |
| 基座 digest 变化 | 变了   | `FROM` 之后的层全部重建           |
| 索引解析失败     | 空     | 脚本自动降级 `CACHE=off` 全量重建 |

机制细节见[缓存实现](../cache-implementation.md)。

## 源失效怎么判断

`apk add` 报错时先确认「源主机是否按平台替换正确」，再看错误里的 URL：

| 症状                                    | 常见原因                                                     | 处置                                                   |
|-----------------------------------------|--------------------------------------------------------------|--------------------------------------------------------|
| 新 minor 首次构建 404                   | 腾讯云还没同步该分支的 `vX.Y` 路径                           | 等同步，或临时用官方源验证；不要改 Dockerfile 写死路径 |
| CNB 侧解析到 `dl-cdn`                   | `sed` 没执行（顺序写反、层被缓存、改了 `repositories` 路径） | 检查换源与 `apk add` 是否同层                          |
| GitHub 侧解析到 `mirrors.cloud.tencent` | 误把 CNB 的 Dockerfile 复制过去                              | 两份副本的换源段本来就不对称，按平台分别维护           |
| `WARNING: ... temporary error` 后成功   | 单个源短暂失败，apk 会继续尝试其它源                         | 看日志里的 `WARNING`，不要只看退出码                   |

`apk add` 的第一个错误就带着出错仓库的 URL；所有源都失败才退出。排查时先看 `WARNING` 指向哪个源，再判断是同步延迟还是换源写错。

## 信任面

- 包只从 Alpine 官方仓库（或其同构镜像）安装，`apk` 会校验包签名；
- 不从 GitHub / 任意 URL 下载 tar 包并执行；
- 换源只换主机名，不引入新的信任方：腾讯云镜像的内容与官方一致，风险落在「同步延迟」而不是「内容被改」。

## 相关文档

- [格式化与本地工具链](formatting.md)
- [CI 与定时任务](ci-and-schedules.md)
- [Alpine 镜像文档](../alpine/README.md)
- [Chromium 镜像文档](../chromium/README.md)
- [Firefox 镜像文档](../firefox/README.md)
