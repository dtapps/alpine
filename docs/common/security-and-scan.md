# 扫描与安全基线（全仓库共用）

> 仓库没有应用代码、依赖清单或测试用例，安全基线只守两条边界：镜像里进了什么，以及流水线扫了什么、失败会不会拦住合并。三个镜像共用同一套扫描配置与门禁语义。

## 两条边界

| 边界       | 内容                                             | 一旦放宽会怎样                             |
|------------|--------------------------------------------------|--------------------------------------------|
| 镜像内容面 | 包全部来自 Alpine 官方源，安装动作只有 `apk add` | 供应链信任面扩大到「某个 URL 上的 tar 包」 |
| 扫描面     | 平台扫描覆盖整仓，`.scanignore` 只有两条排除     | 写死的凭证、越界的包不再被发现             |

## 扫描能力

| 能力                    | 触发事件                            | 关键配置                                                          | 门禁                 |
|-------------------------|-------------------------------------|-------------------------------------------------------------------|----------------------|
| 敏感信息扫描（secrets） | 平台内置，不由本仓库 workflow 定义  | `.cnb/security/code_scan_config.yml` 里 `ignoreFrom: .scanignore` | 不在流水线内阻断     |
| 开源组件漏洞（SCA）     | `push` 全量 / `pull_request.target` | `scanMode: full` + `publish: true` / `failOnSeverity: high`       | push 出报告，PR 阻断 |
| License 扫描            | 同上                                | `scanMode: full` / `diff` + `failOnSeverity: high`                | push 出报告，PR 阻断 |
| SBOM                    | 同上                                | `format: spdx` + `publish: true` / `scanMode: diff`               | 不阻断               |
| AI 代码评审             | `pull_request`                      | `model: deepseek-v4.1-flash`、`exclude_categories: style,nit`     | 不阻断               |
| 扫描统计（sechook）     | `pull_request`                      | `max_display_authors: 5`、`sensitive_disabled: false`             | 不阻断               |
| 扫描配置自检            | `pull_request`                      | `args: [validate]`                                                | 配置不合法即失败     |

## 门禁语义

- **push 侧不设门禁**：`failOnSeverity` 在 `sca.yml` 里是注释状态，只留 `publish: true`。全量报告是基线，上游未修的 CVE 必然出现；设门禁只会让每次 push 常红，基线也就没人看。
- **PR 侧是唯一硬门禁**：漏洞与 License 扫描都写 `failOnSeverity: high`，high 及以上必须在这一版解决或证明误报。
- **AI 评审不阻断**：`fail_on_critical: false`，阻断权留给 SCA；`exclude_categories: style,nit` 让评论集中在 security / bug / perf / maintainability。
- **sechook 与配置自检不看漏洞内容**：前者只汇总各作者的问题分布，后者只校验扫描配置本身合法。

构建流水线不响应 PR，所以「Dockerfile 改坏」没有 PR 门禁兜底，需要本地构建或手动触发验证。

## `.scanignore`

gitignore 语义：每一条都是排除，`!` 前缀才重新纳入。它被 `code_scan_config.yml` 引用两次，对 secrets 与 SCA 同时生效：

```yaml
secrets:
  scan:
    ignoreFrom: .scanignore

software-composition-analysis:
  scan:
    ignoreFrom: .scanignore
```

当前只有两条：`.cnb/bug.png` 与 `.cnb/hi.gif`。二进制资源在 secrets 的高熵匹配里只会误报，SCA 也不解析图片。

原则是「排除面最小」：按实际报出的路径补，绝不预先给 `node_modules/`、`vendor/`、`*.pem` 这类本仓库不存在的路径开口子。

### 新增一条排除要写清

1. 为什么它是噪音（二进制、生成物、不参与解析的格式）；
2. 排除了会漏掉什么检测；
3. 什么条件下能删掉。

当前刻意不排除 `Dockerfile*`、`build-*.sh`、`.cnb/workflows/**`、`.cnb.yml`、`Makefile`、`.yamlfmt`：它们是 SCA 的扫描对象，或只有 `${}` 引用、保留才能发现「误把密钥写进 env」。

## 凭证只走 imports

```yaml
imports:
  - https://cnb.cool/dtapp/envs/-/blob/main/docker.yml
  - https://cnb.cool/dtapp/envs/-/blob/main/npc.yml
```

脚本只读 `${CNB_TOKEN}` / `${CNB_TOKEN_USER_NAME}`，仓库里零凭证。脚本侧还有三条约束：

- `docker login` 走 `--password-stdin`，token 不出现在命令行；
- `set -eu`，缺变量立即失败；
- 退出时 `trap` 删掉 `~/.docker/config.json`，不在 Runner 留登录态。

## 依赖更新节奏

「依赖」就是各镜像 `apk add` 的包加上 Alpine 基座本身，补丁节奏等于上游 Alpine 的节奏。装包层的缓存键带 APK 索引指纹，索引不变就命中，任何包升级就重跑 `apk add`——重建仍然等于刷新依赖。

```text
SCA 报告 high / critical
  → 确认是哪个包
  → 上游 Alpine 是否已发布修复
      ├─ 已修复 → 等下一次定时构建，或立即手动触发
      └─ 未修复 → 等上游；不要用 .scanignore 或注释 failOnSeverity 让报告消失
```

历史镜像不回溯修复；按 digest 固定的旧产物不会带上后续补丁。

## 各镜像的攻击面

| 镜像     | 运行用户                  | 包闭包 / 体积（实测）                       | 专属说明                                                          |
|----------|---------------------------|---------------------------------------------|-------------------------------------------------------------------|
| Alpine   | root（显式）              | 9 个显式包，几十 MB                         | 排障工具是刻意保留；无 `ENTRYPOINT` / `CMD`                       |
| Chromium | root，预置 `chrome` 10001 | 184 个包 / 761 MiB installed（3.24）        | `--no-sandbox` 由使用方决定；`Dockerfile.headless` 仅本地派生     |
| Firefox  | `firefox` 10001           | 51 个直接依赖 / 265.4 MiB installed（3.25） | 不支持 `--no-sandbox`；沙箱问题用 `MOZ_DISABLE_CONTENT_SANDBOX=1` |

层扫描未接入：扫描覆盖的是 `Dockerfile` 里的依赖声明，不是镜像层内的二进制。制品未签名，强校验只能按 digest。

## 报告问题

先分清「本仓库配置/流水线问题」「上游 Alpine 包漏洞」「敏感问题」三类；敏感问题不要开公开 issue。渠道与要素见 [SECURITY](../../SECURITY.md)。

## 相关文档

- [SECURITY](../../SECURITY.md)
- [CI 与定时任务](ci-and-schedules.md)
- [元数据与徽章](metadata.md)
- [Alpine 安全基线](../alpine/security-baseline.md)
- [Chromium 安全基线](../chromium/security-baseline.md)
- [Firefox 安全基线](../firefox/security-baseline.md)
