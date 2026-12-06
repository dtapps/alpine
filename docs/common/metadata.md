# 元数据与徽章（全仓库共用）

> 每次构建把镜像版本、digest、基座、APK 索引指纹、已装包版本、两个平台的体积与构建时间写成当前 commit 的元数据。三个镜像共用同一套机制，只是文件名、key 前缀与浏览器版本字段不同。

## 写入链路

```text
构建脚本
  ├─ 解析基座 / 记录基座 digest
  ├─ 原生双架构构建（各推 `<版本>-linux-<arch>`）+ 合并清单
  ├─ 冒烟 + 提升 `<major.minor>` / `latest`
  ├─ imagetools inspect 取 index digest
  ├─ 逐平台取镜像清单 --raw，求 layers + config 体积
  ├─ docker run 读 apk 数据库（按镜像取包版本）
  └─ heredoc 写 annotation JSON
          │
          ▼
CNB：cnbcool/annotations（type: ADD, fromJsonFile）
      → 当前 commit 元数据 → /-/badge/annotation/commit/latest/{key}
GitHub：Step Summary + upload-artifact（保留 30 天）
```

元数据挂 commit 而不是 tag：本仓库不发版，commit 是唯一稳定的关联点。

## 文件与 key 前缀

| 镜像     | CNB 文件                        | GitHub 文件                        | key 前缀        |
|----------|---------------------------------|------------------------------------|-----------------|
| Alpine   | `.cnb/annotation.json`          | `.github/annotation.json`          | 无（`image_*`） |
| Chromium | `.cnb/annotation-chromium.json` | `.github/annotation-chromium.json` | `chromium_`     |
| Firefox  | `.cnb/annotation-firefox.json`  | `.github/annotation-firefox.json`  | `firefox_`      |

前缀保证三条流水线写同一 commit 时互不覆盖。GitHub 侧的 `revision` 与 CNB 侧的 `revision` 都来自平台内置变量（`GITHUB_SHA` / `CNB_COMMIT`）。

## 插件限制

`cnbcool/annotations` 的 `type: ADD` 是新增或覆盖语义：

- key 只允许 `0-9a-zA-Z_-`；
- value 不允许含换行。

所以脚本只输出一层、单行的扁平 JSON；包版本明细用空格分隔的单行串。

## 公共 key

| key（以 `<前缀>` 表示镜像前缀） | 语义                                   | 来源                                                                                                 |
|---------------------------------|----------------------------------------|------------------------------------------------------------------------------------------------------|
| `<前缀>image_ref`               | 镜像地址（不含标签）                   | 脚本里的 `${IMAGE}`                                                                                  |
| `<前缀>image_version`           | 本次产物的 Alpine 版本                 | 从基座容器读出的实际版本                                                                             |
| `<前缀>image_digest`            | 多架构 index 摘要                      | `imagetools inspect` 的 `Digest:` 行                                                                 |
| `<前缀>image_digest_short`      | 去 `sha256:` 后前 12 位，仅用于徽章    | `cut -c1-12`                                                                                         |
| `<前缀>image_size`              | amd64 单平台压缩体积                   | 平台清单里 config 与各 layer 的 `size` 合计                                                          |
| `<前缀>image_size_arm64`        | arm64 单平台压缩体积                   | 同上                                                                                                 |
| `<前缀>base_image`              | 本次叠的基座引用                       | 解析出的 `<仓库 slug>:<alpine 版本>`                                                                 |
| `<前缀>base_digest`             | 基座 index digest                      | `imagetools inspect <基座> --format '{{.Manifest.Digest}}'`                                          |
| `<前缀>apk_index_digest`        | APK 索引 sha256，装包层击穿点          | build 阶段在基座容器 `apk update` 后对 `APKINDEX.*` 求 sha256（按架构）；merge 不构建，写 `per-arch` |
| `<前缀>apk_versions`            | 已装/关键包版本（单行 `name=version`） | 产物容器读 `/lib/apk/db/installed`                                                                   |
| `<前缀>cache`                   | 本次是否使用 registry 缓存             | `on` / `off`                                                                                         |
| `<前缀>built_at`                | 本次实际构建时刻（UTC）                | `date -u +%Y-%m-%dT%H:%M:%SZ`                                                                        |
| `revision`                      | 构建对应的提交 SHA                     | `CNB_COMMIT` / `GITHUB_SHA`                                                                          |

Alpine 基础镜像没有独立的浏览器版本字段；Chromium 与 Firefox 各多一个 `<前缀>version`（`chromium_version` / `firefox_version`），记录浏览器精确版本。

## built_at 与提交时间

- `built_at` 是**本次运行的真实时刻**，只写进元数据、不进镜像。标签不带日期，它是判断「这份元数据是不是今天这次构建」的唯一依据。
- Alpine 额外记录 `source_date`（`git log -1 --format=%cI`），作为 `BUILD_DATE` 进镜像、落成 OCI `created` 标签。Chromium / Firefox 的 `BUILD_DATE` 同样来自最后一次提交时间。

两者混用会把「今天重跑两天前的提交」误读成「两天前构建的」。

## 体积为什么按平台分别算

1. manifest list 没有「总拉取体积」，把两个架构相加是虚构数字；
2. index 条目的 `size` 是清单 JSON 自身的几百字节，不是层体积；
3. 只有镜像清单才含 `layers`。

算法：从 index 里按 `Platform.Architecture` 挑出平台清单 digest → `imagetools inspect <镜像>@<digest> --raw` → 确认含 `"layers"` → 求和 `layers[].size` 与 `config.size`。两个架构都记，只查 amd64 会漏掉 arm64 包解析异常。

## `-1` 与 `unknown`

- 取不到平台清单 digest、原文不含 `layers`、或求和小到不可能（脚本按镜像设阈值），都输出 `-1`，再格式化成 `unknown`；
- digest 取不到写 `unknown`；
- 索引解析失败时 `apk_index_digest` 记 `unknown`，同时 `cache` 降级为 `off`。

徽章灰色 `unknown` 有两种成因：这次没取到值，或这个 key 从未写入。它不代表 0，也不代表体积很小。

## 徽章地址

```text
https://cnb.cool/<owner>/<repo>/-/badge/annotation/commit/latest/{key}
```

路径里的 `commit/latest` 指最新提交这一维度，与镜像标签 `latest` 无关。GitHub 侧没有 commit annotation，徽章只来自 CNB。

## 重跑同一 commit

`type: ADD` 对同一 commit 是覆盖语义：只保留最后一次构建结果。要长期锁定产物，按 `*_image_digest` 以 digest 拉取。

## 本地核对

```bash
IMAGE=<镜像地址>
STAMP=<alpine 版本>

# index digest（对应 *_image_digest）
docker buildx imagetools inspect "${IMAGE}:${STAMP}" --format '{{.Manifest.Digest}}'

# 平台清单 digest（示例 amd64）
PLATFORM_DIGEST=$(docker buildx imagetools inspect "${IMAGE}:${STAMP}" --format \
  '{{range .Manifest.Manifests}}{{if and (eq .Platform.OS "linux") (eq .Platform.Architecture "amd64")}}{{.Digest}}{{end}}{{end}}')

# 层体积（字节）
docker buildx imagetools inspect "${IMAGE}@${PLATFORM_DIGEST}" --raw \
  | grep -o '"size":[[:space:]]*[0-9]\+' | grep -o '[0-9]\+' | awk '{s+=$1} END{print s+0}'
```

把 index 本身丢进 `--raw` 没有 `layers`，求和只有几 KB，不能当体积用。

## 各镜像的 key 明细

- [Alpine 基础镜像](../alpine/metadata-and-badges.md)
- [Chromium 镜像](../chromium/metadata-and-badges.md)
- [Firefox 镜像](../firefox/metadata-and-badges.md)

## 相关文档

- [CI 与定时任务](ci-and-schedules.md)
- [标签契约](tags.md)
- [故障排查（各镜像）](../alpine/troubleshooting.md)
