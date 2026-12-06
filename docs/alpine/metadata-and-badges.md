# 构建元数据与徽章

> 写入链路、插件限制、公共 key、体积算法、`-1` / `unknown` 与徽章地址是三个镜像共用的，见 [元数据与徽章（共享）](../common/metadata.md)。本篇只列本镜像的 key 明细、与其他镜像的差异，以及本地核对命令。

## 文件与前缀

本镜像写 `.cnb/annotation.json`（GitHub 侧 `.github/annotation.json`），key **不带前缀**，`revision` 是唯一与浏览器镜像共享的 key。因此同一个 commit 上三条流水线各自写各自文件，互不覆盖。

## 生成的 JSON

```json
{
  "image_digest": "sha256:...",
  "image_digest_short": "前 12 位",
  "image_version": "3.25.1",
  "alpine_version": "3.25.1",
  "base_image": "alpine:latest",
  "base_digest": "sha256:...",
  "apk_index_digest": "9f2c…",
  "apk_versions": "alpine-baselayout=3.7.0-r0 busybox=1.37.0-r19 curl=8.15.0-r0 …",
  "cache": "on",
  "image_size": "12.3MB",
  "image_size_arm64": "12.1MB",
  "built_at": "2026-10-30T08:53:44Z",
  "source_date": "2026-10-30T16:12:00+08:00"
}
```

| key                  | 语义                                  | 来源                                                                                                            |
|----------------------|---------------------------------------|-----------------------------------------------------------------------------------------------------------------|
| `image_digest`       | 本次构建的 index 摘要                 | `imagetools inspect ${IMAGE}:${STAMP} --format '{{.Manifest.Digest}}'`                                          |
| `image_digest_short` | 去掉 `sha256:` 后的前 12 位           | 上面的 digest，只用于徽章                                                                                       |
| `image_version`      | 本次构建的版本标签名                  | 解析出的 `ALPINE_REAL`，如 `3.25.1`                                                                             |
| `alpine_version`     | 解析出的基座实际版本（不是 `latest`） | 一次性容器里 `cat /etc/alpine-release`，去掉 `-rN` 后缀                                                         |
| `base_image`         | 构建时用的基座引用                    | `FROM` 用的那个值，`alpine:${ALPINE_REF}`，默认即 `alpine:latest`                                               |
| `base_digest`        | 当时基座引用的 index digest           | `imagetools inspect alpine:${ALPINE_REF} --format '{{.Manifest.Digest}}'`                                       |
| `apk_index_digest`   | APK 仓库索引的 sha256，装包层击穿点   | build 阶段一次性容器里 `apk update` 后对 `/var/cache/apk/APKINDEX.*` 求 `sha256`（按架构）；merge 写 `per-arch` |
| `apk_versions`       | 已装软件包版本明细（`name=version`）  | 产物容器里读 `/lib/apk/db/installed` 的 `P:` / `V:` 行，空格分隔、单行                                          |
| `cache`              | 本次是否使用 registry 缓存            | `on` / `off`；索引解析失败时脚本自动降级成 `off`                                                                |
| `image_size`         | amd64 单平台压缩体积                  | 该平台镜像清单里各 layer 之和加 config 的 `size`                                                                |
| `image_size_arm64`   | arm64 单平台压缩体积                  | 同上                                                                                                            |
| `built_at`           | 本次**实际构建时刻**（UTC）           | `date -u +%Y-%m-%dT%H:%M:%SZ`                                                                                   |
| `source_date`        | git 提交时间，进镜像的 `created` 标签 | `git log -1 --format=%cI`，取不到回落 `1970-01-01T00:00:00Z`                                                    |

## 与其他镜像的差异

- 本镜像**没有** `<前缀>version`（浏览器精确版本）字段：产品版本就是 Alpine 版本。
- 本镜像**有** `source_date`，浏览器镜像的 `BUILD_DATE` 同样来自最后一次提交时间，但不写进 annotation。
- `image_version` 与 `alpine_version` 恒等（标签名就是解析出的基座版本），两个都留着：前者是「推上去的标签」，后者是「基座是谁」，给标签加后缀时前者会变、后者不变。
- 基座是上游 `alpine:latest`，所以 `base_image` 是 `alpine:latest` 而不是自建镜像；`base_digest` 记录当时上游那份，几个月后 `alpine:latest` 已前移，只能靠它回查。

## 徽章

```text
https://cnb.cool/dtapp/alpine/-/badge/annotation/commit/latest/{key}
```

README 用了 `image_size`、`image_size_arm64`、`image_digest_short`、`image_version`；其余 key 用同一条路径也能读到。

徽章显示 `unknown` 时：先确认构建成功且 `cnbcool/annotations` 那一步跑过，再查 Commit → 元数据页面里 key 是否存在，最后看日志里有没有「体积解析失败」那一行。

## 本地核对

```bash
IMAGE=docker.cnb.cool/dtapp/alpine
STAMP=3.25.1

# 1. 版本标签（多架构 index）的 digest
docker buildx imagetools inspect "${IMAGE}:${STAMP}" --format '{{.Manifest.Digest}}'

# 2. 该平台镜像清单的 digest（示例 amd64，换 arm64 只改 Architecture）
PLATFORM_DIGEST=$(docker buildx imagetools inspect "${IMAGE}:${STAMP}" --format \
  '{{range .Manifest.Manifests}}{{if and (eq .Platform.OS "linux") (eq .Platform.Architecture "amd64")}}{{.Digest}}{{end}}{{end}}')

# 3. 该镜像清单里的层体积合计（字节）
BYTES=$(docker buildx imagetools inspect "${IMAGE}@${PLATFORM_DIGEST}" --raw \
  | grep -o '"size":[[:space:]]*[0-9]\+' | grep -o '[0-9]\+' | awk '{s+=$1} END{print s+0}')

# 4. 换算成 MB，与徽章值对照
awk -v b="${BYTES}" 'BEGIN{printf "%.1fMB\n", b/1048576}'
```

第 3 步必须用第 2 步的平台清单 digest；把 index 本身丢进 `--raw` 没有 `layers`，求和只有几 KB。

## 相关文档

- [元数据与徽章（共享）](../common/metadata.md)
- [CI 流水线](ci-pipeline.md)
- [镜像与标签](images-and-tags.md)
- [故障排查](troubleshooting.md)
- [维护手册](maintenance.md)
