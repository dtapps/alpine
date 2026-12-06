# 安全基线

> 攻击面来自镜像里 Firefox 那一整套运行时依赖（显式 6 个包，加上由 `so:` 依赖自动带入的 51 个直接依赖）以及它叠的本仓库 Alpine 基座，而不是本仓库的代码：这里把「镜像里进了什么」与「流水线扫了什么、失败了会不会拦住合并」逐项对上号，并说明 `.scanignore` 为什么只有两条排除。

## 前提

仓库里没有任何应用代码、依赖清单或测试用例，只有三份发布用的 Dockerfile（Alpine 基座、Chromium、Firefox）与两套平台的流水线定义。安全基线因此只守两条边界。

| 边界       | 内容                                                                                                                        | 一旦放宽会怎样                             |
|------------|-----------------------------------------------------------------------------------------------------------------------------|--------------------------------------------|
| 镜像内容面 | 进镜像的包全部来自上游 Alpine 源，安装动作只有一次 `apk add`（显式 6 个，其余 51 个直接依赖由 `firefox` 的 `so:` 自动带入） | 供应链信任面扩大到「某个 URL 上的 tar 包」 |
| 扫描面     | 平台扫描能力覆盖整仓，`.scanignore` 只排除两张二进制图片                                                                    | 写死的凭证、越界的包不再被任何扫描发现     |

## 镜像内容面

| 面       | 现状                                                                                                                                                                                                                                                                                          | 理由                                                                                                                                       |
|----------|-----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------|--------------------------------------------------------------------------------------------------------------------------------------------|
| 包来源   | 一次 `apk add` 显式装 6 个包：`firefox`、`ca-certificates`、`font-freefont`、`fontconfig`、`tzdata`、`tini`；`glib`、`pango`、`gdk-pixbuf`、`gtk+3.0`、`nss`、`freetype`、`harfbuzz`、`libstdc++`、`ffmpeg-libavcodec` 等 51 个直接依赖由 `firefox` 的 `so:` 自动带入；全部来自 Alpine 官方包 | 不存在把远程脚本管道喂给 shell 的装法，也不从 GitHub 取二进制                                                                              |
| 运行用户 | 默认 root；镜像预置 `firefox`（UID/GID 10001、家目录 `/home/firefox`、`/work`），但不切换 `USER`                                                                                                                                                                                              | 无头 Firefox 在容器里以 root 运行通常需要 `MOZ_DISABLE_CONTENT_SANDBOX=1` 排障；下游写一行 `USER firefox` 即可切换。生产请自行评估沙箱需求 |
| 排障工具 | 跟随基座：有 `curl`、`netcat-openbsd`、`drill`、`git`，没有 `bind-tools`、`vim`、`python`                                                                                                                                                                                                     | 工具集由本仓库的 Alpine 基座统一提供，Firefox 镜像不额外加装也不削减；要更多工具请基于本镜像派生，而不是要求这里加包                       |
| 体积     | 装包闭包实测（Alpine 3.25 / x86_64）：51 个直接依赖 / 265.4 MiB installed / 98.2 MiB 下载；镜像整体比纯 alpine 基础镜像大一个数量级                                                                                                                                                           | `firefox` 是大型 C++ 程序，还要拉上 `gtk+3.0`、`pango`、`harfbuzz` 这套图形与文本栈，体积属于预期                                          |
| 制品签名 | 未签名                                                                                                                                                                                                                                                                                        | 制品库只负责存储与分发；强校验的替代手段是按 digest 固定拉取                                                                               |
| 层扫描   | 未接入                                                                                                                                                                                                                                                                                        | 扫描覆盖的是 `Dockerfile` 里 `apk add` 的依赖声明，不是镜像层内的二进制                                                                    |
| 凭证     | 仓库内零凭证                                                                                                                                                                                                                                                                                  | 见下文「凭证只走 imports」                                                                                                                 |

容器内是 root、不内置启动参数这两条是刻意选择而不是疏忽：`--headless`、`--profile`、是否禁用内容沙箱这类参数取决于使用方的运行环境，写进基础镜像的 `ENTRYPOINT` 等于替下游决定启动方式，[CONTRIBUTING](../../CONTRIBUTING.md) 的硬性规则明确禁止。Firefox 也不认 Chromium 的 `--no-sandbox` / `--disable-dev-shm-usage`，照搬那些参数不会生效。排障工具不在 Firefox 层追加，直接沿用基座那一套。取舍的完整表述在 [SECURITY](../../SECURITY.md)。

## 受控例外：自建 headless 镜像会固化启动参数

CI 发布的中性镜像不内置参数。需要「默认无头 + 优雅收尸」的下游可以自己写一个很短的派生镜像（Firefox 没有像 Chromium 那样的 `Dockerfile.headless` 配方）：

```dockerfile
FROM docker.cnb.cool/dtapp/alpine/firefox:latest
ENV MOZ_HEADLESS=1
ENTRYPOINT ["/sbin/tini", "--", "firefox"]
```

| 面       | 现状                                   | 意味着什么                             |
|----------|----------------------------------------|----------------------------------------|
| 无头     | 由 `MOZ_HEADLESS=1` 默认开启           | 不需要每次在命令行传 `--headless`      |
| 收尸     | `tini` 作为 PID 1                      | 浏览器进程退出后容器能正常结束         |
| 可撤销   | 覆盖 `ENTRYPOINT` 或 `MOZ_HEADLESS=0`  | 需要交互式调试时用中性镜像即可         |
| 适用边界 | 面向「自用、不想每次都拼命令行」的场景 | 生产用途仍需自行评估内容沙箱与网络权限 |

参数本身没有新增供应链信任面（不下载、不执行外部脚本），但它改变了运行时的安全默认值，所以在这里单独列一条。中性镜像的取舍与完整参数说明见 [SECURITY](../../SECURITY.md) 与 [Dockerfile 解析](dockerfile.md)。

## 体积与依赖数量带来的攻击面

纯 alpine 镜像的攻击面是 `apk-tools` 加少量基础库；本镜像多出 Firefox 与它的一整套渲染依赖，多出来的部分集中在三处：

| 来源             | 表现                                                                                                                                                         | 处置方式                                                                                                                                                                                                                                                                |
|------------------|--------------------------------------------------------------------------------------------------------------------------------------------------------------|-------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------|
| 依赖数量         | 装包闭包实测 51 个直接依赖（显式 6 个 + 由 `so:` 依赖带入的其余包，再叠加传递依赖），各有自己的 CVE 通告与修复节奏，SCA 报出的条目数量级上多于纯 alpine 镜像 | 每天 `02:05` 重建 `latest` 跟随上游；全量报告只作为基线，不为「让报告变绿」去排除路径                                                                                                                                                                                   |
| Firefox 自身 CVE | 浏览器是高频披露的组件：渲染引擎、JS 引擎、网络栈都在其中                                                                                                    | 本仓库不自行编译 Firefox，`firefox` 版本由所基于的 Alpine 版本仓库决定，因此**跟进节奏 = 上游 Alpine 仓库的节奏**；上游更新包后重建即带上，本仓库没有独立的修复动作。主版本漂移可以被 `EXPECTED_FIREFOX_MAJOR` 断言拦下（填了断言值时构建显式失败），不会被悄悄带进镜像 |
| 体积             | 闭包 265.4 MiB installed（3.25），层数不多但每层都大                                                                                                         | 体积本身不是漏洞，但层内二进制越多，未被当前扫描覆盖的 CVE 面就越大；见上文「镜像内容面」的「层扫描」一行                                                                                                                                                               |

对下游的含义：依赖 `latest` 的下游每天都在跟随 Firefox 补丁；钉在旧 digest 或旧版本标签上的下游不会自动获得任何 Firefox 修复。想要「既固定又跟进」的做法是定期重钉 digest，而不是长期不重建。

## 流水线扫描能力

| 能力                    | 触发事件                            | 关键配置                                                          | 门禁                 |
|-------------------------|-------------------------------------|-------------------------------------------------------------------|----------------------|
| 敏感信息扫描（secrets） | 平台内置，不由本仓库 workflow 定义  | `.cnb/security/code_scan_config.yml` 里 `ignoreFrom: .scanignore` | 不在流水线内阻断     |
| 开源组件漏洞（SCA）     | `push` 全量 / `pull_request.target` | `scanMode: full` + `publish: true` / `failOnSeverity: high`       | push 出报告，PR 阻断 |
| License 扫描            | 同上                                | `scanMode: full` / `scanMode: diff` + `failOnSeverity: high`      | push 出报告，PR 阻断 |
| SBOM                    | 同上                                | `format: spdx` + `publish: true` / `scanMode: diff`               | 不阻断               |
| AI 代码评审             | `pull_request`                      | `model: deepseek-v4.1-flash`、`exclude_categories: style,nit`     | 不阻断               |
| 扫描统计（sechook）     | `pull_request`                      | `max_display_authors: 5`、`sensitive_disabled: false`             | 不阻断               |
| 扫描配置自检            | `pull_request`                      | `args: [validate]`                                                | 配置不合法即失败     |

门禁语义值得单独说清，因为它决定了「红灯要不要修」：

- push 侧的 `failOnSeverity` 在 `.cnb/workflows/sca.yml` 里是注释状态，只留 `publish: true`。全量扫描在 push 上的用途是留下报告基线：上游未修的 CVE 必然出现，若设门禁，每次 push 都会因为本仓库修不了的上游漏洞而变红，基线也就没人看了。注意 SCA 不挂在定时构建上，所以它是否门禁与 `latest` 是否继续跟随上游补丁无关。
- PR 侧的漏洞扫描与 License 扫描都写了 `failOnSeverity: high`，这是唯一的硬门禁：high 及以上必须在这一版里解决或证明是误报。
- AI 代码评审的 `fail_on_critical: false` 也是刻意设置：评审输出的是建议，阻断权留给 SCA。`exclude_categories: style,nit` 把风格与吹毛求疵类建议压掉，使评论集中在 security、bug、perf、maintainability。
- `cnb-sechook` 只汇总展示（统计各作者的问题分布），`code-security-config` 只校验扫描配置本身合法，两者都不看漏洞内容。
- 构建流水线只有手动与定时两个入口，PR 不会触发镜像构建，所以「Dockerfile 改坏」没有 PR 门禁兜底：要本地构建或手动触发一次验证后再合并。

SCA 扫描的对象是 `Dockerfile` 里 `apk add` 的依赖声明，所以这份报告天然把「Firefox 及其运行时依赖」当成本仓库的组件清单：显式 6 个包全部会进 SBOM，`firefox` 自己的 CVE 也在其中；由 `so:` 依赖带入的那些包同样在镜像里，但没有在 Dockerfile 里显式声明，报告的可读性比显式列出时差一些。

## `.scanignore` 的语义

`.scanignore` 是 gitignore 语义：文件里每一条都是「排除」，只有 `!` 前缀才是重新纳入。它被 `.cnb/security/code_scan_config.yml` 用 `ignoreFrom` 引用两次，对 secrets 与 SCA 都生效。

```yaml
secrets:
  scan:
    ignoreFrom: .scanignore

software-composition-analysis:
  scan:
    ignoreFrom: .scanignore
```

两类能力口径一致时集中写一份就够；只有某一类需要不同排除面时才改 `code_scan_config.yml`，让它指向另一个文件。当前 `.scanignore` 只有两条：`.cnb/bug.png` 与 `.cnb/hi.gif`，理由是二进制资源在 secrets 的高熵匹配里只会产生误报，SCA 也不解析图片。本仓库没有业务代码、没有依赖清单，因此也不需要为 `node_modules/`、`vendor/` 这类路径预先开口子。

原则是「排除面最小」：每多加一条，安全扫描面就少一块。所以规则按实际报出的路径补，绝不预先放宽——包括不提前写好 `node_modules/`、`vendor/`、`*.pem` 这类本仓库根本不存在的路径。

## 新增一条排除要写清什么

1. **为什么它是噪音**：二进制、生成物、压缩包，或者不参与解析的格式，写清依据而不是「感觉没用」。
2. **放弃了什么检测**：这条路径原本归哪类扫描、排除后会漏掉什么样的改动。若答不上来，说明它不该被排除。
3. **什么条件下能删掉**：例如 `.cnb/bug.png` 的注释里写了「若某次扫描并未对这两个文件报错，可以整段删除，让扫描面保持最大」。没有退出条件的排除会永久留在文件里。

当前刻意**不**排除的路径，以及原因：

| 路径                               | 留在扫描面内的理由                                                                                         |
|------------------------------------|------------------------------------------------------------------------------------------------------------|
| `.cnb/docker/Dockerfile.firefox`   | SCA 的扫描对象：`apk add` 的包漏洞靠它发现，排除等于放弃 Firefox 检测                                      |
| `.cnb/docker/Dockerfile.headless`  | Chromium 的本地派生配方，只有 `ENV`、`ENTRYPOINT` 与标签，无凭证；保留才能发现「误把密钥写进 `ENV`」的改动 |
| `.cnb/scripts/build-firefox.sh`    | 只通过 `${CNB_TOKEN}` / `${CNB_TOKEN_USER_NAME}` 取值，无字面量凭证                                        |
| `.cnb/workflows/**`                | 只有 `${}` 引用，保留才能发现「误把密钥写进 `env`」的改动                                                  |
| `.cnb.yml`、`Makefile`、`.yamlfmt` | 配置与格式化规则，无凭证内容                                                                               |

## 凭证只走 imports

构建流水线在 `imports` 里引入组织密钥仓库，脚本只读环境变量：

```yaml
imports:
  - https://cnb.cool/dtapp/envs/-/blob/main/docker.yml
  - https://cnb.cool/dtapp/envs/-/blob/main/npc.yml
```

构建脚本**不在** `imports` 里：CNB 会对被引入文件里的 `${...}` 做变量改写，把脚本放进 imports 会让 `sed: can't read "${DOCKERFILE:-...}"` 这类表达式在执行前就被破坏。脚本留在仓库里，由 stage 的 `source` 执行。

```bash
# 仓库里只应出现变量引用，不应出现 token 字面量
grep -rn 'CNB_TOKEN' .cnb/
grep -rn 'CNB_TOKEN_USER_NAME' .cnb/
```

这也是为什么 `.scanignore` 不需要排除任何脚本：没有可排除的凭证，排除只会削弱「误写凭证」的检出能力。写死 token 会被敏感信息扫描拦下，但不能指望扫描兜底，硬性规则见 [CONTRIBUTING](../../CONTRIBUTING.md)。

## 依赖更新节奏

这个仓库的「依赖」分三层：本仓库构建的 Alpine 基座（CI 按 `<仓库 slug>:<version>` 取 digest）、一次 `apk add` 显式装的 6 个包（含 `tzdata`）、以及由 `firefox` 的 `so:` 依赖自动带入的其余包（3.25 上 51 个直接依赖 / 265.4 MiB installed）。三者都不锁具体包版本，补丁节奏等于上游 Alpine 的补丁节奏。

| 对象                                                                             | 版本由谁决定                                     | 补丁怎么进来                                                                                                                     |
|----------------------------------------------------------------------------------|--------------------------------------------------|----------------------------------------------------------------------------------------------------------------------------------|
| 基座 `<仓库 slug>:<alpine 版本>`                                                 | `version` 入参只选基座分支；产物版本由容器内解析 | 基座任务每天 `00:05` 重建 `latest`；Firefox 按 digest 引用，digest 一变 `FROM` 下游自动失效；手动版本需基座先有同名标签          |
| `firefox`                                                                        | 该 Alpine 分支仓库里的 firefox 包（3.25 = 161）  | **装包层按 APK 索引指纹失效 + 定时任务 02:05**；索引变化就重跑 `apk add`，换大版本只能换 Alpine 分支，填了断言时可拦下主版本漂移 |
| 其余显式包（`ca-certificates`、`font-freefont`、`fontconfig`、`tzdata`、`tini`） | 同上                                             | 同上                                                                                                                             |
| 由 `so:` 依赖带入的包（`glib`、`pango`、`nss`、`freetype` …）                    | 由 `firefox` 的依赖关系决定                      | 同上；它们随 `firefox` 一起升级，本仓库没有独立的升级动作                                                                        |

`APK_INDEX_DIGEST` 是装包层前面的一行 `echo`。CI 在基座容器里 `apk update` 后对 `APKINDEX` 求 `sha256`，索引不变则整层命中，任何包升级则 `apk add` 重跑。这取代了旧的 `CACHE_BUST`：不再按日期击穿，也不会在「上游没变」时白装一遍。机制见[缓存实现](../cache-implementation.md)。

`version` 只影响 Alpine 版本，不能用来挑 Firefox 版本——这是与「浏览器发行版镜像」最容易混淆的一点。默认值必须钉分支还有一层原因：`firefox` 在 **community** 仓库，而 community 只维护到「下一个 stable 发布」，之后该分支的 firefox 就冻住了（3.20/3.21/3.22 分别停在 132/136/142，3.20 已 EOL）；长期停在老分支等于把浏览器 CVE 锁死。

主版本漂移可以主动设拦网：`EXPECTED_FIREFOX_MAJOR` 默认空（不校验）；填了主版本后，构建期断言 `firefox --version`，不符时**显式失败**并打印实际版本。定时任务不传该值，所以不会因为上游换主版本变红；想盯版本就手动触发时填，或在 Dockerfile 里固定。

| 标签                     | 更新方式                                  | 补丁进入镜像的时间 |
|--------------------------|-------------------------------------------|--------------------|
| `latest`                 | 每天 `02:05`（Asia/Shanghai）定时构建一次 | 上游发版后最迟次日 |
| `<major.minor>`          | 同一次构建提升，基座对齐后跟随 `latest`   | 同 `latest`        |
| `<alpine 版本>` / 单平台 | 每次构建都被同名覆盖                      | 同 `latest`        |

推荐的处理链条「上游已修则重建」：

```text
SCA 报告出现 high / critical
  → 确认是哪个包（firefox / nss / freetype / tzdata …）
  → 查上游 Alpine 是否已发布该包的修复版本
      ├─ 已修复 → 重建：latest 等次日 02:05 自动跟随（基座 00:05 先更新），或立即手动触发
      │            <alpine 版本> 与单平台标签每次构建都会覆盖，不会落后
      └─ 未修复 → 无可执行动作，等上游；不要用 .scanignore 或注释 failOnSeverity
                  让报告消失，否则「上游已修」的时点就无人发现
```

若命中的是 `firefox` 自身的 CVE，判断依据同样在上游 Alpine 的包版本，而不是 Firefox 项目的发布时间表：上游把带修复的包推进仓库后，下一次重建才会进入镜像。

历史镜像不做回溯修复，按 digest 固定的旧产物不会带上任何后续补丁。整体取舍见 [维护手册](maintenance.md) 与 [SECURITY](../../SECURITY.md)。

## 报告问题

先分清是「本仓库的配置/流水线问题」「上游 Alpine 包漏洞」还是「敏感问题」，三类的渠道不同，敏感问题不要开公开 issue。分类表与报告要素在 [SECURITY](../../SECURITY.md)；提交前请先看 [CONTRIBUTING](../../CONTRIBUTING.md) 的流程约定。

报告 Firefox 渲染相关问题时，请说明是否以 root 运行、是否设置了 `MOZ_DISABLE_CONTENT_SANDBOX`、`/dev/shm` 大小与完整的启动参数，否则很难区分「镜像缺依赖」与「运行参数不对」，排查路径见 [排错手册](troubleshooting.md)。

## 相关文档

- [SECURITY](../../SECURITY.md)
- [CI 流水线](ci-pipeline.md)
- [维护手册](maintenance.md)
- [排错手册](troubleshooting.md)
- [架构](architecture.md)
