# GitHub Action：alpine-run

> 仓库根目录的 [`action.yml`](../action.yml) 是一个 **composite action**：在原生 runner 上执行命令、导出环境变量、按需上传产物。它不拉镜像、不起容器、不调用 `docker run`，也不安装系统依赖。三个发布镜像的消费方式仍见 [README](../README.md) 与各镜像文档。

## 什么时候用

| 场景                                                           | 用哪个                                                   |
|----------------------------------------------------------------|----------------------------------------------------------|
| 只想在工作区里跑一条命令、传几个 env、把产物传成 artifact      | 本 action（`uses: dtapps/alpine@<ref>`）                 |
| 需要 Alpine 的 `apk` / `drill` / `nc` 等工具，或无头浏览器环境 | 直接用发布镜像：`docker run` 或 workflow 的 `container:` |
| 需要可复现的浏览器版本与字体                                   | 钉 digest 的 Chromium / Firefox 镜像                     |

本 action 与镜像是两条独立消费路径：**镜像负责环境，action 只负责编排**。本 action 不读取也不校验 `ghcr.io/dtapps/alpine` 的标签；命令用到的工具由调用方 runner 事先备好。

## 最小示例

第三方仓库：

```yaml
jobs:
  native-run:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - uses: dtapps/alpine@main # 生产环境建议钉 tag 或 commit SHA
        with:
          command: |
            mkdir -p out
            printf 'hello\n' > out/hello.txt
          env: |
            FOO=bar
          bin-dir: out
          artifact-name: hello
```

本仓库自测时用相对路径（仍需先 `actions/checkout`）：

```yaml
- uses: ./
  with:
    command: 'echo ok'
```

`command` 在 `working-directory` 下执行；`bin-dir` 相对 `working-directory` 解析，最终 artifact 路径是 `<working-directory>/<bin-dir>`（工作区根下就是 `<bin-dir>`）。`bin-dir` 留空则不上传；非空但目录里没文件会触发 `actions/upload-artifact` 的 `if-no-files-found: error`。

## 输入

| 输入                | 默认值   | 说明                                                                                     |
|---------------------|----------|------------------------------------------------------------------------------------------|
| `working-directory` | `.`      | 相对仓库根的执行目录；不接受绝对路径或 `C:` 这类盘符路径                                 |
| `command`           | 必填     | 在原生 runner 上执行的命令字符串，由 `native-shell` 执行                                 |
| `native-shell`      | `bash`   | GitHub 支持的 shell 名：`bash` / `sh` / `pwsh` 等；Windows 上要用 PowerShell 就设 `pwsh` |
| `env`               | 空       | 多行 `KEY=VALUE`，逐行校验后写入 `GITHUB_ENV`，对后续步骤（含本次 `command`）生效        |
| `bin-dir`           | 空       | 产物目录，相对 `working-directory`；留空不上传 artifact                                  |
| `artifact-name`     | `alpine` | artifact 名称；留空时用默认值                                                            |

`env` 是 **每行一个 `KEY=VALUE`**，值里可以再带 `=`，但不要写多行值；变量名只允许字母、数字、下划线，且不能以数字开头。值按字面写入 `GITHUB_ENV`，`$VAR` 不会在本 action 里提前展开。

## 执行模型

`runs.using: composite`，四个步骤按序执行：

1. **Resolve paths** — `scripts/action/resolve-paths.sh` 校验相对路径，把 `workdir` / `artifact_name` / `artifact_path` 写入 `GITHUB_OUTPUT`。
2. **Export env** — `scripts/action/export-env.sh` 校验并写入 `GITHUB_ENV`。
3. **Run command** — 在解析后的 `working-directory` 里，用 `native-shell` 执行 `command`。
4. **Upload artifact** — 仅 `bin-dir` 非空时执行，固定用 `actions/upload-artifact@v7`。

没有 `RUNNER_OS` 限制：Linux / macOS / Windows 的原生 runner 都能跑，前提是命令所需工具已存在。helper 步骤固定用 `bash` 并通过 `${GITHUB_ACTION_PATH}` 调脚本；这两个脚本是 POSIX `sh`（`#!/bin/sh` + `set -eu`），不依赖两平台的镜像构建脚本。

## 旧输入迁移

本 action 已不再消费镜像，以下输入被移除，**没有等价替代**：

| 旧输入                                            | 现在怎么办                                                                |
|---------------------------------------------------|---------------------------------------------------------------------------|
| `image` / `image-tag` / `image-registry`          | 删除。需要 Alpine 工具链或浏览器就改用发布镜像；本 action 不再选镜像/标签 |
| `container-shell: /bin/sh -c`                     | 改用 `native-shell: sh`（传 shell 名，不是带参数的 argv 字符串）          |
| `command`                                         | 保留，但改为在原生 runner 上执行                                          |
| `env`                                             | 保留，语义从 `docker --env` 改为写 `GITHUB_ENV`                           |
| `working-directory` / `bin-dir` / `artifact-name` | 保留；`working-directory` 不再映射 `/workspace`                           |

artifact 默认名也随之从 `<image>` 改为 `alpine`；需要原名请显式传 `artifact-name`。

## 维护与验证

- 改输入或步骤契约时，同步更新本文件、根 [`README.md`](../README.md) 与 [`docs/README.md`](README.md) 的入口说明。
- `action.yml` 与 `scripts/action/` 只属于 GitHub 侧的对外 action，**不是** `.cnb/` / `.github/` 那两份构建副本；不需要跨平台同步。
- 改完跑 `make format-yaml`、`make format-shell`，再对 helper 脚本跑 `sh -n` 与 `shellcheck -s sh`。根 `action.yml` 不是 workflow，`actionlint` 不校验它；用 `ruby -ryaml -e 'YAML.load_file("action.yml", aliases: true)'` 过一遍 YAML。
- 自测可用本仓库的 `uses: ./`；第三方引用请钉 tag 或 commit SHA，避免 `main` 漂移。

## 相关文档

- [README](../README.md) —— 三个镜像、快速使用与仓库结构
- [GitHub Actions 与 GHCR](github.md) —— 本仓库的构建流水线与 GHCR 地址契约
- [贡献指南](../CONTRIBUTING.md) —— 提交前检查与硬性规则
