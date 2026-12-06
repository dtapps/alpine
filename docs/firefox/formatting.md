# 格式化与本地工具链

> `make format` 把 YAML、JSON/JSON5、Markdown、Shell、Dockerfile 收敛到同一套规则；规则写在 `scripts/format.sh`、`Makefile` 与 `.yamlfmt` 里，这里逐项解释每个参数为什么这么定。SQL 目标保留但当前无扫描目录，工具缺失时默认跳过。

## 一条命令与它的子目标

| 目标                   | 工具               | 作用范围                                                                 | 关键参数                      |
|------------------------|--------------------|--------------------------------------------------------------------------|-------------------------------|
| `make format`          | 依次调用全部子目标 | 全部                                                                     | 依赖下列 7 个 `format-*`      |
| `make format-yaml`     | yamlfmt            | `.cnb/`、`.github/`、根 `.cnb.yml`、`action.yml` 下的 `*.yml` / `*.yaml` | `-conf .yamlfmt`              |
| `make format-json`     | gojq               | 当前 `JSON_TARGETS=()`，整步跳过                                         | `gojq .`                      |
| `make format-json5`    | jsonfmt            | `.github/renovate.json5`                                                 | `-t`（多行保留尾逗号）        |
| `make format-sql`      | sql-formatter      | 当前 `SQL_TARGETS=()`，整步跳过                                          | `--fix -l sqlite`             |
| `make format-markdown` | markdownfmt        | 仓库内所有 `*.md`，排除 `.git`、`.codebuddy`、`.vscode`                  | `-w`                          |
| `make format-docker`   | dockerfmt          | `.cnb/` 与 `.github/` 下所有 `Dockerfile*`                               | `-w`                          |
| `make format-shell`    | shfmt              | `.cnb/scripts/`、`.github/scripts/`、`scripts/` 下的 `*.sh`              | `-w -i 2 -ci -bn -s -ln bash` |

`Makefile` 里每个 `format-*` 都只有一行 `@bash scripts/format.sh <类型>`，真正的路径、参数与排除规则集中在脚本顶部的「可自定义配置区」。这样做是因为 Make 的每个 recipe 行是独立 shell，`|| exit` 只能结束当前行，工具缺失时容易继续往下跑并误报失败；放进单个脚本后，缺失即跳过、分支天然正确。

```bash
make format          # 全部
make format-yaml     # 只处理 YAML
make format-shell    # 只处理 shell 脚本
```

范围之所以这么定：仓库里需要格式化的只有 `.cnb/`、`.github/` 两套平台胶水、根目录的 `.cnb.yml` / `action.yml`，以及散落在根目录和 `docs/` 的 Markdown。Markdown 用 `find` 全仓扫描并排除编辑器目录，是为了新加的文档自动纳入，不用回来改配置。

反过来说，`format-markdown` 的排除列表是脚本里写死的三条 `-not -path`（`./.git/*`、`./.codebuddy/*`、`./.vscode/*`）。仓库里真出现一类新的编辑器缓存目录时（例如某个 IDE 在根目录生成 `.cursor/`），得回 `scripts/format.sh` 补一条，否则它里面的 Markdown 也会被 `markdownfmt -w` 改写。

## 安装与缺失行为

```bash
go install github.com/google/yamlfmt/cmd/yamlfmt@latest
go install github.com/itchyny/gojq/cmd/gojq@latest
go install github.com/mitranim/jsonfmt/jsonfmt@latest
go install github.com/wasilibs/go-sql-formatter/v15/cmd/sql-formatter@latest
go install github.com/Kunde21/markdownfmt@latest
go install mvdan.cc/sh/v3/cmd/shfmt@latest
go install github.com/reteps/dockerfmt@latest
```

```bash
command -v yamlfmt gojq jsonfmt sql-formatter markdownfmt shfmt dockerfmt
```

脚本**不会自动安装**任何工具：缺失时打印一行「未安装，跳过」和对应的 `go install` 命令，然后继续，`make` 仍以 0 退出。想让 CI 或本地严格失败，用 `FORMAT_STRICT=1 make format`，缺失工具会直接以非 0 退出。

`markdownfmt` 与 `dockerfmt` 没有统一的 `--version` 输出，存在性用 `command -v` 判断；`yamlfmt`、`shfmt` 支持 `--version`，出现 `command not found` 就是没装。

## `.yamlfmt` 逐项

```yaml
formatter:
  type: basic
  indent: 2
  max_line_length: 120
  force_quote_style: single
  retain_line_breaks: true
  retain_line_breaks_single: true
```

| 配置项                      | 值     | 效果                                          |
|-----------------------------|--------|-----------------------------------------------|
| `formatter.type`            | basic  | 保留注释与键顺序的基本格式化，不做 AST 级重排 |
| `indent`                    | 2      | 两空格缩进                                    |
| `max_line_length`           | 120    | 超过 120 字符的标量在此处折行，续行带缩进     |
| `force_quote_style`         | single | 字符串统一单引号，原有的双引号会被改写        |
| `retain_line_breaks`        | true   | 保留原文件的空行分组，多个连续空行收敛为一个  |
| `retain_line_breaks_single` | true   | 单个空行也原样保留                            |

这套规则解释了仓库里为什么到处是单引号：`'**':`、`'crontab: 5 2 * * *':` 这类键在 YAML 里本来就离不开引号（`**` 以 `*` 开头会被当成别名，`crontab: 5 2 * * *` 含「冒号加空格」），规则只决定用哪一种引号。统一之后 diff 里不会出现「引号风格抖动」。`retain_line_breaks*` 两条一起开，是为了让注释分组保持原样——流水线配置里注释承担了说明职责，被合并成一坨就失去可读性。

`.yamlfmt` 不负责跨文件复用：CNB 的 YAML 锚点只在单文件内有效，格式化不会把 `&build_firefox` / `*build_firefox` 改写成 `!reference`。

## shfmt 参数逐项

| 参数       | 含义                                                    |
|------------|---------------------------------------------------------|
| `-w`       | 就地写回文件，不加则只把结果打到 stdout                 |
| `-i 2`     | 缩进 2 个空格                                           |
| `-ci`      | `switch` / `case` 分支相对 `switch` 缩进                |
| `-bn`      | 换行时把二元运算符放到行首（binary ops at line break）  |
| `-s`       | 简化可简化的写法，例如去掉多余的 `${}` 与 `$(( ))` 括号 |
| `-ln bash` | 按 bash 方言解析                                        |

作用范围是三个脚本目录（`.cnb/scripts/`、`.github/scripts/`、`scripts/`），新加脚本自动纳入，不用改配置。构建脚本由流水线以 `source .cnb/scripts/build-firefox.sh` 执行，格式改动不影响执行方式，但改动后要确认 `##[set-output ...]` 那几行没被写坏。

`-ln bash` 看起来与构建脚本的 shebang（`#!/bin/sh`）不一致，这是脚本配置的现状：仓库里同时还格式化 `scripts/format.sh`（`#!/usr/bin/env bash`，用了 `local -a`、进程替换等 bash 特性），所以统一按 bash 方言解析。代价是构建脚本里不要依赖 bash 专有语法——它们会被 `#!/bin/sh` 执行，`local -a`、`[[ ]]` 这类写法在运行期会失败。

## markdownfmt 行为

`make format-markdown` 跑的是 `markdownfmt -w`，逐文件写回。它的实际行为（对照输出即可验证）：

- 表格按每列最长单元格重算宽度，分隔行跟着变长；这是最常见的 diff 来源。
- 连续多个空行收敛为一个，标题、段落、列表、代码块之间补空行。
- Setext 标题（`===` / `---` 下划线）转成 ATX（`#`）。
- 四空格缩进的代码块转成围栏代码块，围栏内的内容一个字都不动。
- 列表符号保持原样（`*` 不会改成 `-`），有序列表的 `1)` 写法也保留。
- 长段落不折行；行尾两个空格构成的硬换行会保留。

所以「我以为只是加了一行」却出现整表重排，是因为列宽被重算；把表格改动单独成一次提交，评审时才看得清内容变化。

## dockerfmt 作用范围

范围是 `.cnb/` 与 `.github/` 两个目录下的 `Dockerfile*`，当前命中的是：

```text
.cnb/docker/Dockerfile.alpine
.cnb/docker/Dockerfile.chromium
.cnb/docker/Dockerfile.firefox
.cnb/docker/Dockerfile.headless
.github/docker/Dockerfile.alpine
.github/docker/Dockerfile.chromium
.github/docker/Dockerfile.firefox
.github/docker/Dockerfile.headless
```

它处理的是 Dockerfile 的排布（指令与参数之间的空格、续行对齐、指令名大小写），不改指令顺序，也不改 `RUN` 里的命令内容——体积相关的清理步骤顺序仍然是人的责任。

不要把这些文件挪出 `.cnb/docker/` / `.github/docker/`：`-f .cnb/docker/Dockerfile.firefox` 是构建脚本的入口，挪走等于同时跳出 `format-docker` 的覆盖。

## CI 不校验格式

流水线里没有 format check 任务：`.cnb/workflows/` 与 `.cnb.yml` 里搜不到 `make format`、`yamlfmt`、`markdownfmt`、`shfmt`、`dockerfmt` 任何一个，也就没有任何「跑格式化并检查 diff」的步骤。这是一处明确取舍：

- 格式不是这个仓库的产物质量指标。镜像能不能构建、漏洞有没有修，才是流水线该拦的东西；多一个必跑任务，每个 PR 都要为它付出一次排队时间。
- 规则与参数口径都写在仓库里（`.yamlfmt` 进版本库、参数在 `scripts/format.sh`），本地跑出的结果与别人一致，不需要靠 CI 兜底；实际安装的工具版本不锁定，升级工具后以 `make format` 的结果为准。
- 代价是执行靠自觉。漏跑就会把格式 diff 混进功能 diff，成本转移给 reviewer。

团队约定落到操作上只有三条：提交前跑 `make format`；PR 描述里不解释格式 diff；reviewer 看到纯格式改动只回一句「跑下 format」，不逐行讨论。完整检查清单在 [CONTRIBUTING](../../CONTRIBUTING.md)。

## 常见格式化 diff 噪音

| 现象                 | 原因                                | 规避方式                                 |
|----------------------|-------------------------------------|------------------------------------------|
| 整张表格每一行都变了 | markdownfmt 按最长单元格重算列宽    | 表格改动单独提交，不要与正文混在一起     |
| 到处多出空行         | 标题、列表、代码块前后被补空行      | 手写时就留空行，与格式化结果一致         |
| 双引号全变单引号     | `force_quote_style: single`         | YAML 里直接写单引号                      |
| 一行长配置被折成两行 | `max_line_length: 120`              | 把长说明写成行尾注释之外的行，或主动断开 |
| 多个空行只剩一个     | `retain_line_breaks` 只保留一组空行 | 只用单个空行分组                         |

## 编辑器保存时格式化

仓库不提供 `.editorconfig` 或编辑器配置，所以「保存即格式化」需要自己挂到这些工具上，且参数必须与 `scripts/format.sh` 逐字一致，否则编辑器每次保存都会产出与 `make format` 相反的结果：

```text
yamlfmt      -conf .yamlfmt
gojq         .
jsonfmt      -t
sql-formatter --fix -l sqlite
markdownfmt  -w
shfmt        -w -i 2 -ci -bn -s -ln bash
dockerfmt    -w
```

最稳的做法是不接钩子，提交前手动跑一次 `make format`；接了钩子就必须对齐缩进宽度（编辑器默认 4 空格缩进会与 `-i 2` 直接打架）和 YAML 规则文件路径。

## 把新文件类型纳入格式化

新增一类文件时，按 `scripts/format.sh` 的结构补一个：

1. 在配置区加 `<TYPE>_CMD`、`<TYPE>_INSTALL`、`<TYPE>_ARGS`、`<TYPE>_TARGETS` 等变量；
2. 写一个 `fmt_<type>()` 函数，沿用 `targets_exist`、`skip`、`command -v` 的写法，失败时 `printf '❌ ...' >&2; return 1`；
3. 在 `main()` 的 `all` 分支和单独子命令分支里各加一行 `run_step`；
4. 在 `Makefile` 加 `format-<类型>` 目标（一行 `@bash scripts/format.sh <类型>`），并把它加进 `format:` 的依赖列表；
5. 同步 [CONTRIBUTING](../../CONTRIBUTING.md) 的工具清单与上面的工具表。

改完先 dry-run 确认目标被串进依赖链，再实际执行一次看输出：

```bash
make -n format
```

## 相关文档

- [CONTRIBUTING](../../CONTRIBUTING.md)
- [Dockerfile 解析](dockerfile.md)
- [CI 流水线](ci-pipeline.md)
- [文档索引](README.md)
