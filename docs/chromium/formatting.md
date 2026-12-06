# 格式化与本地工具链

> 全仓库共用一份配置：七个 `make format-*` 目标、工具缺失时跳过、`FORMAT_STRICT=1`、CI 不校验格式等公共规则见 [格式化与本地工具链（共享）](../common/formatting.md)。

本镜像只涉及两处：

| 对象       | 路径                                                                                                        | 工具      |
|------------|-------------------------------------------------------------------------------------------------------------|-----------|
| Dockerfile | `.cnb/docker/Dockerfile.chromium`、`.github/docker/Dockerfile.chromium`（`Dockerfile.headless` 也在此范围） | dockerfmt |
| 构建脚本   | `.cnb/scripts/build-chromium.sh`、`.github/scripts/build-chromium.sh`                                       | shfmt     |

提交前跑 `make format`；只改脚本时至少 `sh -n <file>`。CI 没有 format check，格式 diff 会拖慢评审。

## 相关文档

- [格式化与本地工具链（共享）](../common/formatting.md)
- [Dockerfile 解析](dockerfile.md)
- [CI 流水线](ci-pipeline.md)
