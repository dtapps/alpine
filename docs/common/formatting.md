# 格式化与本地工具链（全仓库共用）

> 三个镜像共用一份配置：`Makefile` 只做入口转发，真正的参数、扫描路径与「工具缺失时怎么办」都写在 [`scripts/format.sh`](../../scripts/format.sh) 顶部的可配置区。本文只描述与镜像无关的公共部分；每个镜像文档里不再重复。

## 一条命令与七个子目标

| 目标                   | 工具          | 作用范围                                          | 关键参数                      |
|------------------------|---------------|---------------------------------------------------|-------------------------------|
| `make format`          | 依次调用七项  | 全部                                              | 依赖下面七个目标              |
| `make format-yaml`     | yamlfmt       | `.cnb`、`.github`、`.cnb.yml`、`action.yml`       | `-conf .yamlfmt`（存在时）    |
| `make format-json`     | gojq          | `JSON_TARGETS`，当前为空 → 跳过                   | 无                            |
| `make format-json5`    | jsonfmt       | `.github/renovate.json5`                          | `-t`（保留尾逗号）            |
| `make format-sql`      | sql-formatter | `SQL_TARGETS`，当前为空 → 跳过                    | `--fix -l sqlite`             |
| `make format-markdown` | markdownfmt   | 全仓 `*.md`，排除 `.git`、`.codebuddy`、`.vscode` | `-w`                          |
| `make format-shell`    | shfmt         | `.cnb/scripts/`、`.github/scripts/`、`scripts/`   | `-w -i 2 -ci -bn -s -ln bash` |
| `make format-docker`   | dockerfmt     | `.cnb`、`.github` 下所有 `Dockerfile*`            | `-w`                          |

`format` 只是依赖集合，`make` 按依赖顺序串行执行，第一个失败就停，所以一次只会看到一个失败点。

## 工具缺失时跳过，CI 想要强制时用 FORMAT_STRICT

`scripts/format.sh` 不会自动安装任何工具：`command -v` 找不到时打印安装提示并跳过该步（退出码 0），其余步骤照常跑。

```bash
FORMAT_STRICT=1 make format   # 缺任何一个工具就失败，CI/评审环境用这个
```

这是有意的取舍：本机只改文档的人不需要装 dockerfmt，只改脚本的人不需要 sql-formatter。CI 想强制时显式开 `FORMAT_STRICT=1`。

## 安装

```bash
brew install shfmt yamlfmt markdownfmt dockerfmt
# 其它工具按脚本顶部 *_INSTALL 的提示用 go install
go install github.com/google/yamlfmt/cmd/yamlfmt@latest
go install mvdan.cc/sh/v3/cmd/shfmt@latest
go install github.com/Kunde21/markdownfmt@latest
go install github.com/reteps/dockerfmt@latest
go install github.com/itchyny/gojq/cmd/gojq@latest
go install github.com/mitranim/jsonfmt/jsonfmt@latest
go install github.com/wasilibs/go-sql-formatter/v15/cmd/sql-formatter@latest
```

`markdownfmt` 与 `dockerfmt` 没有 `--version`，存在性用 `command -v` 判断即可。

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

| 配置项                      | 值     | 效果                              |
|-----------------------------|--------|-----------------------------------|
| `formatter.type`            | basic  | 保留注释与键顺序，不做 AST 级重排 |
| `indent`                    | 2      | 两空格缩进                        |
| `max_line_length`           | 120    | 超长标量折行                      |
| `force_quote_style`         | single | 字符串统一单引号                  |
| `retain_line_breaks`        | true   | 多个连续空行收敛为一个            |
| `retain_line_breaks_single` | true   | 单个空行原样保留                  |

流水线里到处是 `'crontab: 5 2 * * 1,3,5':` 这类必须带引号的键（含「冒号加空格」），统一单引号后 diff 里不会出现引号风格抖动。

## shfmt 参数

| 参数       | 含义                                          |
|------------|-----------------------------------------------|
| `-w`       | 就地写回                                      |
| `-i 2`     | 两空格缩进                                    |
| `-ci`      | `switch` / `case` 分支相对 `switch` 缩进      |
| `-bn`      | 换行时二元运算符放行首                        |
| `-s`       | 简化可简化写法（多余的 `${}`、`$(( ))` 括号） |
| `-ln bash` | 按 bash 方言解析                              |

`-ln bash` 与 shebang 的 `#!/bin/sh` 不一致是有意的：脚本用了 `local`、`$(...)`、`${DIGEST#sha256:}` 等写法，`posix` 方言会报错或改写。代价是风格以 bash 为准，因此脚本里不要依赖纯 POSIX 不支持的特性。

## markdownfmt 行为

- 表格按每列最长单元格重算宽度，分隔行跟着变长（最常见的 diff 来源）。
- 连续空行收敛为一个，标题/段落/列表/代码块之间补空行。
- Setext 标题转 ATX，四空格代码块转围栏代码块，围栏内容不动。
- 列表符号与有序列表写法保持原样；长段落不折行。

「只加了一行却整表重排」是列宽重算，表格改动单独提交即可看清内容变化。

## dockerfmt 范围

`find .cnb .github -type f -name "Dockerfile*"`：六个 Dockerfile 副本（三镜像 × 两平台）都在范围内。它只处理指令排布（大小写、续行对齐、参数空格），不改 `RUN` 里的命令顺序——体积相关的清理步骤仍然是人的责任。

## CI 不校验格式

`.cnb/workflows/` 与 `.github/workflows/` 里没有 format check 任务。格式不是产物质量指标，规则与参数都在仓库里（`.yamlfmt`、`scripts/format.sh`），本地跑出的结果一致；代价是漏跑会把格式 diff 混进功能 diff。

提交前跑 `make format`；PR 描述不解释格式 diff；reviewer 看到纯格式改动只回一句「跑下 format」。

## 常见格式化 diff 噪音

| 现象                 | 原因                        | 规避方式            |
|----------------------|-----------------------------|---------------------|
| 整张表格每行都变     | markdownfmt 重算列宽        | 表格改动单独提交    |
| 到处多出空行         | 标题/列表/代码块前后补空行  | 手写时就留空行      |
| 双引号全变单引号     | `force_quote_style: single` | YAML 里直接写单引号 |
| 一行长配置被折成两行 | `max_line_length: 120`      | 主动断行            |
| 多个空行只剩一个     | `retain_line_breaks`        | 只用单个空行分组    |

## 新增一类文件

只改 `scripts/format.sh` 顶部的配置区：加 `*_CMD` / `*_INSTALL`、`*_ARGS`、`*_TARGETS`（或 `*_DIRS` + `*_GLOB` + `*_EXCLUDES`），再在 `main()` 的 `all` 分支里串一个 `run_step`。`Makefile` 只在需要单独入口时补一个 `format-<类型>` 目标。

模板形状：

```text
fmt_<类型>() {
  targets_exist "<标签>" ${..._TARGETS[@]+"${..._TARGETS[@]}"} || return 0
  command -v "$..._CMD" >/dev/null 2>&1 || { skip "$..._CMD" "$..._INSTALL" "<类型>" || return 1; return 0; }
  "$..._CMD" ${..._ARGS[@]+"${..._ARGS[@]}"} ...
}
```

改完 `make -n format` 确认串进依赖链，再实跑一次。

## 相关文档

- [贡献指南](../../CONTRIBUTING.md)
- [APK 源与网络](mirrors.md)
- [CI 与定时任务](ci-and-schedules.md)
