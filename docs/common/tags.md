# 标签契约（全仓库共用）

> 三个镜像、两个平台共用同一套 5 标签契约。各镜像的地址、`version` 入参与版本映射见各自文档；这里只写共同规则。

## 5 个标签

| 标签                         | 何时产生                         | 内容                                                   |
|------------------------------|----------------------------------|--------------------------------------------------------|
| `<alpine 版本>`，如 `3.25.1` | 每次构建，构建阶段唯一的 `-t`    | amd64 + arm64 manifest list，同名标签每天被覆盖        |
| `<alpine 版本>-linux-amd64`  | 该架构构建时直接推送             | amd64 单平台镜像清单，digest 与多架构 index 中条目相同 |
| `<alpine 版本>-linux-arm64`  | 同上                             | arm64 单平台镜像清单                                   |
| `<major.minor>`，如 `3.25`   | 冒烟通过 **且基座已对齐** 后提升 | 滚动 minor                                             |
| `latest`                     | 最后提升，条件同上               | 最近一次成功构建                                       |

版本号来自基座：脚本起一个一次性容器读 `/etc/alpine-release`，把 `latest` 解析成确定值。标签里**永远不会出现 `latest`**，也不带日期。

## 基座对齐门禁

两个浏览器镜像的 `<major.minor>` 与 `latest` 只在下面条件同时成立时提升：

1. 本次冒烟通过；
2. 本仓库基座的同名标签已经指向本次使用的基座 digest。

所以手动构建旧分支时，浏览器镜像的 `latest` 会跳过，**不会跑到基座前面**。版本标签（`<alpine 版本>`）在构建阶段就推了，冒烟失败时它指向坏产物，但 `latest` / `<major.minor>` 停在上一份可用产物。

## manifest list 与单平台标签

多架构标签给认识 manifest list 的客户端用：`docker pull` 自动按宿主机架构挑条目。单平台标签给「一标签一平台」的工具链用。

单平台标签由该架构的构建**直接推送**，不是从多架构清单再派生一遍；merge 只负责合成 `<版本>`：

| 平台   | 产生方式                                                                    |
|--------|-----------------------------------------------------------------------------|
| CNB    | `build-<镜像>-<arch>` pipeline 构建后直接 `--push` 到 `<版本>-linux-<arch>` |
| GitHub | 同上；merge job 只校验它与合并后 index 的条目 digest 一致，不重打标签       |

两侧结果一致：单平台标签背后的 digest 与多架构 index 中对应条目相同。核对方式就是比较两处 digest；不一致说明两个架构的构建产物版本不一致（例如一条 build 失败后只重跑了另一条）。

多架构清单的 mediaType 跟子清单走：两个子清单都是 Docker v2 时写 Docker manifest list，其余写 OCI index（CNB 侧由脚本按子清单的 `Content-Type` 判定，GitHub 侧由 `imagetools create` 决定）。两种形状 `docker pull` 都能解析。

单平台标签只承诺那一个架构：在 arm64 上拉 `*-linux-amd64` 会失败。跨架构场景用 `<版本>` / `latest`。

## 按 digest 固定

标签每天被同名覆盖，digest 才是固定点：

```bash
DIGEST=$(docker buildx imagetools inspect <镜像>:latest --format '{{.Manifest.Digest}}')
docker pull "<镜像>@${DIGEST}"
```

元数据里的 `*_image_digest` 是最近一次构建的 index digest；要长期留住某份产物，必须自己抄走或归档。

## 下游怎么选

| 场景                       | 选择                  | 理由                                            |
|----------------------------|-----------------------|-------------------------------------------------|
| 生产、可复现、可审计       | `@sha256:...`         | 唯一不可变引用；镜像未签名，digest 是强校验手段 |
| 跟随上游安全补丁           | `latest`              | 每天定时重建，补丁最迟次日进入                  |
| 固定某条 Alpine 版本线     | `<major.minor>`       | 滚动标签，跟随基座同名标签                      |
| 工具链只吃「一标签一平台」 | `<版本>-linux-<arch>` | 平台写死，代价是失去跨架构可移植性              |

## 改名与删除

标签命名是对外契约（见 [CONTRIBUTING](../../CONTRIBUTING.md)）：

1. 脚本里新旧名字同时打，一次构建双写；
2. 通知下游切换，留迁移窗口；
3. 确认无人引用后再删旧名字。

不要单独删除 `latest` / `<major.minor>` / `<版本>-linux-*`：定时任务每天重推，删除既会与下一次构建冲突，也会让删除窗口内拉取的下游失败。

## 历史与签名

- 历史 digest 不回溯修复，上游发补丁后重建一次即可；
- 同名标签被覆盖后，旧产物只能靠当时记下的 digest 找回；
- 制品库只负责存储与分发，镜像未签名，强校验只能靠 digest。

## 各镜像的地址与专属规则

- [Alpine 基础镜像](../alpine/images-and-tags.md)：`version` 可带 digest（位级复现）
- [Chromium 镜像](../chromium/images-and-tags.md)：`-cjk` / `-headless` 不发布，需要时自行派生
- [Firefox 镜像](../firefox/images-and-tags.md)：无 `Dockerfile.headless`，需要时自己写 `FROM` 派生

## 相关文档

- [CI 与定时任务](ci-and-schedules.md)
- [元数据与徽章](metadata.md)
- [安全策略](../../SECURITY.md)
