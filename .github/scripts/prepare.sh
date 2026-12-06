#!/bin/sh
# ===================================================================
# 构建前的 Runner 准备：释放 GitHub Runner 预装 SDK 占用的磁盘。
#
# 由 .github/workflows/build-{alpine,chromium,firefox}.yml 的 build job 调用，
# linux/amd64 与 linux/arm64 两个原生 Runner、三个镜像共用这一份。
# merge job 只拉镜像跑冒烟，不需要额外磁盘，不调用本脚本。
# ===================================================================

set -eu

# runner 临时盘约 14 GiB：删掉无关的预装 SDK，避免构建期 no space left on device。
# 并发删除预装 SDK：串行会把四个目录的 unlink 耗时相加，这里只等最慢的一个。
sudo rm -rf /usr/share/dotnet &
p1=$!
sudo rm -rf /usr/local/lib/android &
p2=$!
sudo rm -rf /opt/ghc &
p3=$!
sudo rm -rf /opt/hostedtoolcache/CodeQL &
p4=$!
rc=0
for pid in "$p1" "$p2" "$p3" "$p4"; do
  wait "$pid" || rc=1
done
[ "$rc" -eq 0 ] || exit 1
df -h /
