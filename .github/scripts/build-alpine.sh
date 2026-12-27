#!/bin/sh
# ===================================================================
# GitHub Actions 专用（build-alpine 工作流）：两阶段构建并推送
# Alpine 基础镜像到 GHCR
#
#   STAGE=build  → 在 Runner 上构建并推送单架构镜像：
#                  ghcr.io/<owner>/<repo>:<alpine 版本>-linux-<arch>
#   STAGE=merge  → 合并 8 个平台为一个多架构清单：
#                  ghcr.io/<owner>/<repo>:<alpine 版本>，
#                  再校验单平台标签、冒烟、提升 <major.minor> / latest、写元数据
#
# 平台范围与上游一致：amd64 / arm64 / 386 / armv6 / armv7 / ppc64le / riscv64 /
# s390x 共 8 个（上游 alpine 官方镜像没有 loong64、mips64、mips64le，产不出来）。
#
# 这是 .cnb/scripts/build-alpine.sh 的 GitHub 侧副本：两个平台有意各留一份，
# 不互相引用（CNB 侧读取的是 CNB_* 变量、输出 CNB 的 annotation；这里读取的是
# 下面这组 GitHub 语义的变量、输出 Step Summary 用的 JSON）。
# 代价是改标签规则/冒烟断言时要同步两份；收益是任何一侧都不必为对方的约定
# 让路（例如 CNB 的 imports 改写风险、CNB 的 annotation 插件都不再影响这里）。
#
# 与 CNB 侧的差异：CNB 只有两种 Runner，所以按分组串行构建；这里 workflow 用
# matrix 每个架构一个 job 并行跑——amd64 / arm64 在原生 Runner 上，其余 6 个
# 在 amd64 / arm64 Runner 上注册 binfmt 后由 QEMU 模拟，最后由 merge job 合并清单。
#
# 环境变量（默认从 GitHub Actions 内置变量派生，显式传同名变量可覆盖）：
#   REGISTRY_TOKEN 必填，docker login 密码（workflow 里传 secrets.GITHUB_TOKEN；
#                  GITHUB_TOKEN 不会自动进环境变量，这是唯一必须显式传的）
#   STAGE          必填，build 或 merge
#   ARCH           STAGE=build 时必填，取架构表里的 key（amd64 / arm64 / 386 /
#                  armv6 / armv7 / ppc64le / riscv64 / s390x）
#   IMAGE          默认 ghcr.io + GITHUB_REPOSITORY（转小写），完整镜像名
#   REGISTRY_USER  默认 GITHUB_ACTOR
#   REVISION       默认 GITHUB_SHA，写进 OCI revision
#   IMAGE_SOURCE   默认 https://github.com/<GITHUB_REPOSITORY>，写进 OCI source/url
#   version        选填，空/latest = 跟随 Dockerfile 的 alpine:latest
#
# 设计约束（改之前先读，六条互相牵制）：
#   1. 每个架构只构建一次，merge 只合并清单、不重建 —— 单平台标签
#      从同一份合并后 manifest 派生，所以三类标签的 digest 天然相同。
#   2. 基座跟随上游：Dockerfile 的 ARG ALPINE_VERSION 默认 latest，定时任务
#      每天重建就能吃到新补丁甚至新小版本；具体版本由脚本解析成 3.25.1 这种
#      确定值，写进标签与 OCI label，标签名因此永远是可读的 alpine 版本号。
#   3. 标签就是 alpine 版本号（不加日期）：merge 先推 <版本>，冒烟通过后才提升
#      latest / minor。同名标签每天被覆盖，历史只能靠元数据里的 digest 追；
#      冒烟失败时 latest / minor 不动。
#   4. 必须 source 执行：GITHUB_OUTPUT 与 export 只在当前 shell 生效，
#      用 `sh build-alpine.sh` 跑会静默丢掉这两件事。
#   5. registry 缓存按「上游是否真的变了」失效：装包层的缓存键里带 APK 索引
#      指纹（apk update 后对 APKINDEX 求 sha256）。索引不变就命中；任何包升级
#      就重跑 apk add。每日 cron 仍然检查上游，但没变化时不再白装一遍。
#      缓存 ref 按架构拆成 <镜像>:buildcache-<arch>，matrix 并行写时不会互相覆盖。
#      CACHE=off 可退回全量重建。
#   6. build 阶段只推 <版本>-linux-<arch>；合并、冒烟、提升全部在 merge 阶段，
#      冒烟失败时多架构 <版本> / latest / minor 都不会动。
#
# 依赖：docker buildx（setup-buildx-action 提供）、jq 可选（体积精确求和）。
# ===================================================================

set -eu

# ---------- 常量 ----------
# 路径写死：脚本始终从仓库根目录执行（workflow 里 checkout 后即是）。
DOCKERFILE=".github/docker/Dockerfile.alpine"
STAGE="${STAGE:-}"
ARCH="${ARCH:-}"
EPOCH_DATE="1970-01-01T00:00:00Z"
# 1 MiB：正常 alpine 派生镜像不可能低于此值，低于说明拿到的不是镜像清单
MIN_IMAGE_BYTES=1048576
# 构建元数据落盘位置：workflow 的 Step Summary / artifact 步骤读它
ANNOTATION_FILE=".github/annotation.json"
# registry 缓存：每个镜像用自己的 <镜像>:buildcache-<arch>，不和下游/上游共用
CACHE_REF_SUFFIX="buildcache"
CACHE_MODE="min"

# ---------- 输出助手 ----------
info() { printf '  %s\n' "$*"; }
warn() { printf '警告: %s\n' "$*" >&2; }
die() {
  printf '错误: %s\n' "$*" >&2
  exit 1
}

# ---------- CACHE 开关 ----------
# on（默认）：读写 <镜像>:buildcache-<arch>；off：--no-cache 全量重建。
# 缓存解析失败时脚本会自动把本次降级成 off，不会带着空键去读旧缓存。
CACHE="${CACHE:-on}"
case "${CACHE}" in
  on | off) : ;;
  *) die "CACHE 只接受 on / off，收到：${CACHE}" ;;
esac

# ---------- STAGE / ARCH ----------
case "${STAGE}" in
  build | merge) : ;;
  *) die "STAGE 只接受 build / merge，收到：${STAGE:-空}" ;;
esac

# ---------- 架构表 ----------
# 唯一的事实来源：key（标签后缀 + 缓存后缀）→ buildx platform / OCI index 条目。
#   key 会出现在 <版本>-linux-<key> 与 buildcache-<key> 里，只能含标签允许的字符，
#   所以 linux/arm/v7 记作 armv7、linux/386 记作 386。
#   index 条目里的 architecture + variant 是下游 docker pull --platform 的匹配依据：
#   arm 必须带 v6 / v7，否则 linux/arm/v7 仍然拉到 no match。
#   顺序同时是 merge 阶段拼 index 的顺序，以及「必须 8 个平台」的校验依据。
ALL_ARCHES="amd64 arm64 386 armv6 armv7 ppc64le riscv64 s390x"

platform_for() ( # $1=key → buildx --platform
  case "$1" in
    amd64) printf 'linux/amd64\n' ;;
    arm64) printf 'linux/arm64\n' ;;
    armv7) printf 'linux/arm/v7\n' ;;
    armv6) printf 'linux/arm/v6\n' ;;
    386) printf 'linux/386\n' ;;
    ppc64le) printf 'linux/ppc64le\n' ;;
    riscv64) printf 'linux/riscv64\n' ;;
    s390x) printf 'linux/s390x\n' ;;
    *) return 1 ;;
  esac
)

arch_for() ( # $1=key → OCI index 条目里的 architecture
  case "$1" in
    armv6 | armv7) printf 'arm\n' ;;
    *) printf '%s\n' "$1" ;;
  esac
)

variant_for() ( # $1=key → OCI index 条目里的 variant（空 = 不写该字段）
  case "$1" in
    armv6) printf 'v6\n' ;;
    armv7) printf 'v7\n' ;;
    *) printf '\n' ;;
  esac
)

PLATFORM="linux/amd64"
if [ "${STAGE}" = "build" ]; then
  [ -n "${ARCH}" ] || die "STAGE=build 需要 ARCH=<架构 key>，收到：空（可选：${ALL_ARCHES}）"
  PLATFORM="$(platform_for "${ARCH}")" \
    || die "未知架构：${ARCH}（可选：${ALL_ARCHES}）"
else
  [ -z "${ARCH}" ] || die "STAGE=merge 不接受 ARCH（收到：${ARCH}）"
fi
# 容器解析跟随目标平台：build 阶段读的是该平台自己的 APKINDEX，必须进它的镜像；
# merge 阶段在 amd64 上跑。
RUN_PLATFORM="${PLATFORM}"

# ---------- APK 索引指纹 ----------
# 把「当前仓库里有什么包」压缩成一个确定值：apk update 后对 APKINDEX 求 sha256。
# 它进 Dockerfile 装包层的命令文本，于是：
#   索引没变 → 缓存键不变 → 命中；
#   任何包升级 → 索引变化 → 装包层重跑，拿到新包。
# 这比「按天击穿」精确：没变化时不会白装一遍，有变化时也不会漏。
# 解析失败输出空串，调用方据此关闭缓存（宁可全量重建，也不读可能过期的缓存）。
# GitHub runner 在境外，直连 Alpine 官方源最快，不设任何镜像加速；
# 指纹必须与实际构建用的同一套源，不要从 CNB 侧复制换源分支。
resolve_apk_index_digest() ( # $1=基础镜像引用
  ref=$1
  docker run --rm --platform "${RUN_PLATFORM}" "${ref}" sh -eu -c '
    apk update >/dev/null 2>&1
    printf "APK_INDEX_DIGEST=%s\n" \
      "$(cat /var/cache/apk/APKINDEX.* 2>/dev/null | sha256sum | cut -d" " -f1)"
  ' 2>/dev/null | sed -n 's/^APK_INDEX_DIGEST=//p' | tail -n 1 | tr -d '[:space:]'
)

# ---------- 0. 环境检查与默认值 ----------
# 与 CNB 侧从内置变量取地址（CNB_DOCKER_REGISTRY + CNB_REPO_SLUG_LOWERCASE）同理：
# GitHub 侧优先从 Actions 内置变量派生，不把 ghcr.io/<owner>/<repo> 写死在 workflow 里。
#   IMAGE          ← ghcr.io + GITHUB_REPOSITORY（转小写）
#   REGISTRY_USER  ← GITHUB_ACTOR
#   REVISION       ← GITHUB_SHA
#   IMAGE_SOURCE   ← https://github.com/<GITHUB_REPOSITORY>
# 显式传同名变量可覆盖（fork、本地复跑、试推时用）。
: "${REGISTRY_TOKEN:?缺少环境变量 REGISTRY_TOKEN（workflow 里传 secrets.GITHUB_TOKEN）}"

version="${version:-}"
_slug="$(printf '%s' "${GITHUB_REPOSITORY:-}" | tr '[:upper:]' '[:lower:]')"
REGISTRY_USER="${REGISTRY_USER:-${GITHUB_ACTOR:-}}"
REVISION="${REVISION:-${GITHUB_SHA:-unknown}}"
IMAGE_SOURCE="${IMAGE_SOURCE:-https://github.com/${GITHUB_REPOSITORY:-}}"

[ -n "${REGISTRY_USER}" ] || die "无法确定 REGISTRY_USER：请在 GitHub Actions 里运行（GITHUB_ACTOR 自动可用），或显式传 REGISTRY_USER"

# 镜像名：优先用显式传入的 IMAGE，否则从 GITHUB_REPOSITORY 派生
if [ -z "${IMAGE:-}" ]; then
  [ -n "${_slug}" ] || die "无法确定 IMAGE：请在 GitHub Actions 里运行（GITHUB_REPOSITORY 自动可用），或显式传 IMAGE=ghcr.io/<owner>/<repo>"
  IMAGE="ghcr.io/${_slug}"
fi
case "${IMAGE}" in
  *//* | */) die "IMAGE 含空路径段：${IMAGE}" ;;
esac
case "${IMAGE}" in
  */*/*) : ;;
  *) die "IMAGE 必须形如 ghcr.io/<owner>/<repo>，收到：${IMAGE}" ;;
esac
case "${IMAGE_SOURCE}" in
  *://*) : ;;
  *) die "无法确定 IMAGE_SOURCE（得到：${IMAGE_SOURCE:-空}）：请在 GitHub Actions 里运行，或显式传 IMAGE_SOURCE=https://github.com/<owner>/<repo>" ;;
esac

REGISTRY="${IMAGE%%/*}"
case "${REGISTRY}" in
  *.* | localhost) : ;;
  *) die "IMAGE 必须带 registry 前缀（如 ghcr.io/<owner>/<repo>），收到：${IMAGE}" ;;
esac
# GHCR 的仓库名必须小写；大写会在 push 阶段才被拒，提前拦下来
case "${IMAGE}" in
  *[A-Z]*) die "IMAGE 不能含大写字母：${IMAGE}" ;;
esac

# 凭证只在本次构建内有效：结束时删掉登录态，避免残留在 runner 上
set +u
HOMEDIR="$HOME"
set -u
[ -n "$HOMEDIR" ] || HOMEDIR=/root

# ---------- 心跳 ----------
# 长时间无输出的 job 会被 CI 判为卡死并取消。后台进程定期往 stderr 打一行，
# 让 docker buildx build / docker pull / registry 轮询这些静默步骤期间也有输出。
# 走 stderr：stdout 上的 ##[set-output] 与命令替换不能被心跳行污染。
# HEARTBEAT_INTERVAL 可覆盖秒数；设 0 表示关闭。
HEARTBEAT_INTERVAL="${HEARTBEAT_INTERVAL:-60}"
case "${HEARTBEAT_INTERVAL}" in
  '' | *[!0-9]*) die "HEARTBEAT_INTERVAL 必须是非负整数秒，收到：${HEARTBEAT_INTERVAL}" ;;
esac
HEARTBEAT_PID=""
heartbeat_loop() {
  while :; do
    sleep "${HEARTBEAT_INTERVAL}"
    printf '[heartbeat] %s 构建仍在进行...\n' "$(date -u '+%H:%M:%SZ')" >&2
  done
}
heartbeat_start() {
  [ "${HEARTBEAT_INTERVAL}" -gt 0 ] || return 0
  heartbeat_loop &
  HEARTBEAT_PID=$!
}
heartbeat_stop() {
  [ -n "${HEARTBEAT_PID}" ] || return 0
  kill "${HEARTBEAT_PID}" 2>/dev/null || :
  HEARTBEAT_PID=""
}

cleanup() {
  heartbeat_stop
  rm -f "$HOMEDIR/.docker/config.json"
}
trap cleanup EXIT
heartbeat_start

echo "=============================="
if [ "${STAGE}" = "build" ]; then
  echo "🔧 构建单架构基础镜像（GHCR / linux-${ARCH}）"
else
  echo "🔗 合并多架构清单并发布基础镜像（GHCR）"
fi
echo "=============================="

# ---------- 1. version 校验 ----------
# 入参只有这几种形态：留空（= 跟随 Dockerfile 默认，即 latest）、latest、
# 3.25 / 3.25.1、3.25.1@sha256:<64 位 hex>。
case "$version" in
  '' | latest) : ;;
  *)
    printf '%s' "${version}" \
      | grep -Eq '^[0-9]+\.[0-9]+(\.[0-9]+)?(@sha256:[0-9a-f]{64})?$' \
      || die "version 只接受 latest / 3.25 / 3.25.1 / 3.25.1@sha256:<digest>，收到：${version}"
    ;;
esac

# ---------- 2. 基座引用 ----------
if [ -n "$version" ]; then
  ALPINE_REF="$version"
  info "version 入参 $version"
else
  [ -f "$DOCKERFILE" ] \
    || die "找不到 $DOCKERFILE（当前目录 $(pwd)）：请在仓库根目录执行本脚本"
  ALPINE_REF="$(sed -n 's/^ARG ALPINE_VERSION=//p' "$DOCKERFILE" | head -n 1 \
    | sed 's/[[:space:]]*#.*//' | tr -d '[:space:]')"
  [ -n "${ALPINE_REF}" ] || die "无法从 $DOCKERFILE 解析 ARG ALPINE_VERSION"
  info "version 未传：使用 $DOCKERFILE 里的 ${ALPINE_REF}"
fi

# ---------- 3. 解析基座的实际版本与 digest ----------
# 标签里不能出现 latest：下游看到 3.25.1 才知道自己吃到的是哪个版本。
info "解析基座 alpine:${ALPINE_REF} 的实际版本"
ALPINE_REAL="$(docker run --rm --platform "${RUN_PLATFORM}" "alpine:${ALPINE_REF}" \
  cat /etc/alpine-release 2>/dev/null | sed 's/-r[0-9]*$//' | tr -d '[:space:]' || true)"
printf '%s' "${ALPINE_REAL}" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+$' \
  || die "无法解析 alpine:${ALPINE_REF} 的版本（得到：${ALPINE_REAL:-空}），检查 Docker 服务与网络"
BASE_DIGEST="$(docker buildx imagetools inspect "alpine:${ALPINE_REF}" \
  --format '{{.Manifest.Digest}}' 2>/dev/null || true)"
[ -n "${BASE_DIGEST}" ] || BASE_DIGEST="unknown"
# 滚动 minor 固定取 major.minor（3.25.1 → 3.25，后续把 3.25 指到最新一次）
MINOR="$(printf '%s' "${ALPINE_REAL}" | cut -d. -f1,2)"

# ---------- 3.5 解析 APK 索引指纹（缓存击穿点） ----------
# 装包层的缓存键里会带这个值。索引不变 → 命中；任何包升级 → 重跑 apk add。
# 解析失败就把本次降级成 CACHE=off：宁可全量重建，也不读可能过期的缓存。
# 只在 build 阶段解析：每个架构的 job 解析自己那份 APKINDEX（不同架构的索引不同），
# merge 阶段不构建，写进元数据的值是 per-arch 标记（而不是某一个架构的指纹，免得误导）。
APK_INDEX_DIGEST="per-arch"
if [ "${STAGE}" = "build" ] && [ "${CACHE}" = "on" ]; then
  info "解析 APK 仓库索引指纹（缓存击穿点，${PLATFORM}）"
  APK_INDEX_DIGEST="$(resolve_apk_index_digest "alpine:${ALPINE_REF}")"
  if [ -z "${APK_INDEX_DIGEST}" ]; then
    warn "APK 索引解析失败，本次关闭缓存（全量重建）"
    CACHE="off"
    APK_INDEX_DIGEST="unknown"
  else
    info "APK_INDEX_DIGEST ${APK_INDEX_DIGEST}"
  fi
fi

# ---------- 4. 时间戳与标签 ----------
# BUILD_DATE 取最后一次提交时间而非当前时间：同一份源码重复构建出同样的
# config/label，同 STAMP 的两次构建才能逐字节比对。
BUILD_DATE="$(git log -1 --format=%cI 2>/dev/null || true)"
[ -n "${BUILD_DATE}" ] || BUILD_DATE="${EPOCH_DATE}"
# 标签名就是 alpine 的版本号，不加日期：每天重建会覆盖同名标签（3.24.3 → 3.24.3），
# 这是刻意的——alpine 的版本就是产品的版本。代价是「昨天那份」没有标签可指，
# 只能靠元数据里记录的 digest 回查（见第 11 段），所以 built_at 必须每次都写。
STAMP="${ALPINE_REAL}"
VCS_REF="${REVISION}"
VCS_REF_SHORT="$(printf '%s' "${VCS_REF}" | cut -c1-7)"
# 构建时刻只进元数据，不进镜像：进镜像会让同一份源码每次构建的 config 都不同
BUILT_AT="$(date -u +%Y-%m-%dT%H:%M:%SZ)"

info "IMAGE       ${IMAGE}"
if [ -n "${ARCH}" ]; then info "ARCH        ${ARCH}（${PLATFORM}）"; fi
info "ALPINE_REF  ${ALPINE_REF}"
info "ALPINE_REAL ${ALPINE_REAL}"
info "BASE_DIGEST ${BASE_DIGEST}"
info "APK_INDEX   ${APK_INDEX_DIGEST}"
info "CACHE       ${CACHE}"
info "MINOR       ${MINOR}"
info "STAMP       ${STAMP}"
info "SOURCE      ${IMAGE_SOURCE}"
info "BUILD_DATE  ${BUILD_DATE}"
info "VCS_REF     ${VCS_REF}（短 sha ${VCS_REF_SHORT}）"

# ---------- 5. 登录 ----------
info "登录 ${REGISTRY}"
printf '%s' "${REGISTRY_TOKEN}" \
  | docker login -u "${REGISTRY_USER}" --password-stdin "${REGISTRY}" \
  || die "docker login 失败"

# ---------- 6. buildx 自检 ----------
# setup-buildx-action 已创建 docker-container builder；这里只确认可用。
docker buildx version || die "docker buildx 不可用"
docker buildx inspect >/dev/null || die "buildx builder 不可用"

# ---------- 7. 单架构构建（STAGE=build） ----------
# 每个架构在自己的 job 里构建一次，只推 <版本>-linux-<arch>；amd64 / arm64 是原生
# Runner，其余 6 个由 workflow 注册 binfmt 后在同一个 Runner 上模拟。
# 多架构 <版本> 与 latest / minor 由 merge 阶段产生，冒烟失败时它们不会动。
# 缓存 ref 按架构拆分：matrix 并行写同一个 ref 会互相覆盖。
if [ "${STAGE}" = "build" ]; then
  CACHE_REF="${IMAGE}:${CACHE_REF_SUFFIX}-${ARCH}"
  CACHE_FROM_READY=""
  if [ "${CACHE}" = "on" ]; then
    if docker buildx imagetools inspect "${CACHE_REF}" >/dev/null 2>&1; then
      CACHE_FROM_READY=yes
      info "缓存源 ${CACHE_REF} 可读，本次尝试命中"
    else
      info "缓存源 ${CACHE_REF} 还不存在，本次只写不读"
    fi
  fi

  build_image() (
    mode=$1
    set -- \
      -t "${IMAGE}:${STAMP}-linux-${ARCH}" \
      --platform "${PLATFORM}" \
      --pull \
      --build-arg "ALPINE_VERSION=${ALPINE_REF}" \
      --build-arg "IMAGE_VERSION=${STAMP}" \
      --build-arg "IMAGE_SOURCE=${IMAGE_SOURCE}" \
      --build-arg "VCS_REF=${VCS_REF}" \
      --build-arg "BUILD_DATE=${BUILD_DATE}" \
      --build-arg "BASE_DIGEST=${BASE_DIGEST}" \
      --build-arg "APK_INDEX_DIGEST=${APK_INDEX_DIGEST}" \
      --provenance=mode=min \
      --sbom=false
    case "${mode}" in
      on)
        if [ -n "${CACHE_FROM_READY}" ]; then
          set -- "$@" --cache-from "type=registry,ref=${CACHE_REF}"
        fi
        set -- "$@" --cache-to "type=registry,ref=${CACHE_REF},mode=${CACHE_MODE}"
        ;;
      off) set -- "$@" --no-cache ;;
      *) : ;;
    esac
    set -- "$@" -f "${DOCKERFILE}" --push .
    docker buildx build "$@"
  )

  info "构建 ${IMAGE}:${STAMP}-linux-${ARCH}（${PLATFORM}）"
  if [ "${CACHE}" = "off" ]; then
    build_image off || die "docker buildx build 失败（${PLATFORM}，CACHE=off）"
  elif ! build_image on; then
    # 有的 registry 不接受 buildx 缓存清单，而且缓存导出是在镜像推完之后才报错。
    # 去掉缓存重试一次，别让当天的构建白跑。
    warn "带缓存的构建失败（${PLATFORM}）：可能是 registry 不支持 buildx 缓存清单，去掉缓存重试一次"
    build_image plain || die "docker buildx build 失败（${PLATFORM}）"
  fi

  ARCH_DIGEST="$(docker buildx imagetools inspect "${IMAGE}:${STAMP}-linux-${ARCH}" \
    --format '{{.Manifest.Digest}}' 2>/dev/null || true)"
  [ -n "${ARCH_DIGEST}" ] \
    || die "无法读取 ${IMAGE}:${STAMP}-linux-${ARCH} 的 manifest digest"
  info "${PLATFORM} digest ${ARCH_DIGEST}"

  echo "=============================="
  echo "✅ 单架构构建完成 ${IMAGE}:${STAMP}-linux-${ARCH}"
  echo "=============================="
  exit 0
fi

# ---------- 8. 合并多架构清单（STAGE=merge） ----------
# 取某平台「镜像清单」的 digest，而不是 <版本>-linux-<arch> 标签本身的 index
# digest：带 provenance 时那个标签是 index，直接拿来合并会得到嵌套 index。
manifest_digest_for() ( # $1=镜像引用 $2=architecture $3=variant（可空）
  ref=$1
  arch=$2
  variant=${3:-}
  # 单架构产物也可能是普通镜像清单（--provenance=false）：它没有平台列表，
  # 自己的 digest 就是该架构的清单 digest。用 mediaType 判断，不要去读不存在
  # 的 .Manifest.Manifests 字段（普通清单的 .Manifest 是 Descriptor，会报错）。
  media_type="$(docker buildx imagetools inspect "${ref}" \
    --format '{{.Manifest.MediaType}}' 2>/dev/null || true)"
  case "${media_type}" in
    *manifest.list* | *image.index*) : ;;
    *)
      docker buildx imagetools inspect "${ref}" --format '{{.Manifest.Digest}}' 2>/dev/null || true
      return 0
      ;;
  esac
  digest=""
  if command -v jq >/dev/null 2>&1; then
    digest="$(docker buildx imagetools inspect "${ref}" \
      --format '{{json .Manifest.Manifests}}' 2>/dev/null \
      | jq -r --arg a "${arch}" --arg v "${variant}" \
        '.[]? | select((.platform.os // "") == "linux" and (.platform.architecture // "") == $a and ($v == "" or (.platform.variant // "") == $v)) | .digest' \
      | head -n 1 || true)"
  fi
  if [ -z "${digest}" ]; then
    digest="$(docker buildx imagetools inspect "${ref}" --format \
      "{{range \$m := .Manifest.Manifests}}{{with \$m.Platform}}{{if and (eq .OS \"linux\") (eq .Architecture \"${arch}\") (or (eq \"${variant}\" \"\") (eq .Variant \"${variant}\"))}}{{\$m.Digest}}{{end}}{{end}}{{end}}" \
      2>/dev/null | tr -d '\n' || true)"
  fi
  printf '%s\n' "${digest}"
)

# ---------- imagetools create 重试包装 ----------
# 刚写完 registry 缓存清单就回读 blob 时，制品库偶尔返回截断响应
# （copy ...: unexpected EOF），GHCR 也一样可能遇到。重推同一份 manifest 是
# 幂等的：重试 3 次、间隔 5s/10s，全失败才交给调用方 die。与 .cnb/scripts 同构。
create_tag_with_retry() ( # $1=目标标签，其余=源引用（可多个）
  tag=$1
  shift
  retry_n=1
  while [ "${retry_n}" -le 3 ]; do
    if docker buildx imagetools create -t "${tag}" "$@"; then
      return 0
    fi
    if [ "${retry_n}" -eq 3 ]; then
      return 1
    fi
    warn "imagetools create ${tag} 第 ${retry_n} 次失败，$((retry_n * 5)) 秒后重试"
    sleep $((retry_n * 5))
    retry_n=$((retry_n + 1))
  done
  return 1
)

# 逐个架构收集单平台清单 digest：index 里只能放镜像清单，不能放带 attestation 的
# 那层 index（会变成嵌套 index）。
MERGE_SOURCES=""
SET_SEP=""
ENTRY_COUNT=0
for arch in ${ALL_ARCHES}; do
  digest="$(manifest_digest_for "${IMAGE}:${STAMP}-linux-${arch}" "$(arch_for "${arch}")" "$(variant_for "${arch}")")"
  # 单架构标签里只有一份真实清单，variant 没写进索引时回退成只按 architecture 找
  [ -n "${digest}" ] \
    || digest="$(manifest_digest_for "${IMAGE}:${STAMP}-linux-${arch}" "$(arch_for "${arch}")")"
  [ -n "${digest}" ] \
    || die "找不到 ${IMAGE}:${STAMP}-linux-${arch}（$(platform_for "${arch}") 构建可能未完成）"
  info "  ${arch} ${digest}"
  MERGE_SOURCES="${MERGE_SOURCES}${SET_SEP}${IMAGE}@${digest}"
  SET_SEP=" "
  ENTRY_COUNT=$((ENTRY_COUNT + 1))
done

info "合并 ${IMAGE}:${STAMP}（${ENTRY_COUNT} 个平台）"
# shellcheck disable=SC2086 # 这里就是要按空格拆成多个源引用
set -- ${MERGE_SOURCES}
create_tag_with_retry "${IMAGE}:${STAMP}" "$@" \
  || die "合并 ${IMAGE}:${STAMP} 失败（已重试 3 次）"

INDEX_DIGEST="$(docker buildx imagetools inspect "${IMAGE}:${STAMP}" \
  --format '{{.Manifest.Digest}}' 2>/dev/null || true)"
[ -n "${INDEX_DIGEST}" ] || die "无法读取 ${IMAGE}:${STAMP} 的 index digest"

# ---------- 9. 校验合并后的 index 与单平台标签 ----------
# 单平台标签由各 build job 推送，这里只核对它们指向的 digest 与合并后 index 的条目
# 一致。不再重打一遍：多一次 registry 写入没有收益，还会把普通镜像清单换成
# 1 条目的 index（单平台标签的形状就变了）。
# arch + variant 必须逐条命中：arm 少了 v6 / v7 时下游 pull linux/arm/v7 依然 no match。
for arch in ${ALL_ARCHES}; do
  want="$(manifest_digest_for "${IMAGE}:${STAMP}" "$(arch_for "${arch}")" "$(variant_for "${arch}")")"
  got="$(manifest_digest_for "${IMAGE}:${STAMP}-linux-${arch}" "$(arch_for "${arch}")" "$(variant_for "${arch}")")"
  [ -n "${got}" ] \
    || got="$(manifest_digest_for "${IMAGE}:${STAMP}-linux-${arch}" "$(arch_for "${arch}")")"
  [ -n "${want}" ] \
    || die "未在 ${IMAGE}:${STAMP} 中找到 $(platform_for "${arch}") 条目（architecture=$(arch_for "${arch}") variant=$(variant_for "${arch}")）"
  [ "${want}" = "${got}" ] \
    || die "${IMAGE}:${STAMP}-linux-${arch} 指向 ${got:-空}，与 index 条目 ${want} 不一致"
done
info "8 个平台的单平台标签与合并后 index 的条目一致"

# ---------- 10. 冒烟测试（amd64，只跑一次） ----------
# 六项断言：基座版本、时区、源配置（官方 main + community 两行）、八个命令可用性、OCI 版本标签。
# 先显式 pull：buildx --push 只把镜像推进 registry，本地没有；让 `docker run` 隐式
# 拉取会把「Unable to find image ... / Pulling fs layer」写进要断言的输出里。
docker pull --platform linux/amd64 "${IMAGE}:${STAMP}" \
  || die "拉取 ${IMAGE}:${STAMP} 失败，latest 未提升"
info "冒烟测试 ${IMAGE}:${STAMP}（linux/amd64）"
if ! smoke_output="$(docker run --rm --platform linux/amd64 \
  -e EXPECT_ALPINE="${ALPINE_REAL}" "${IMAGE}:${STAMP}" sh -eu -c '
    fail=""
    [ "$(cut -d- -f1 /etc/alpine-release)" = "${EXPECT_ALPINE}" ] || fail="${fail} alpine-release"
    [ "$(cat /etc/timezone 2>/dev/null)" = "Asia/Shanghai" ] || fail="${fail} /etc/timezone"
    [ "$(date +%z)" = "+0800" ] || fail="${fail} date+%z"
    [ "$(wc -l </etc/apk/repositories)" -eq 2 ] || fail="${fail} apk-repositories"
    for b in curl drill git nc nslookup openssl sha256sum shasum; do
      command -v "$b" >/dev/null 2>&1 || fail="${fail} bin:$b"
    done
    if [ -n "${fail}" ]; then printf "FAIL%s" "${fail}"; exit 1; fi
    printf "SMOKE_OK"
  ' 2>&1)"; then
  die "冒烟测试失败，latest 未提升：${smoke_output:-docker run 无输出}"
fi
# 精确相等比对会被 docker 的杂项输出（平台警告、镜像名提示）打破，这里只认标记
case "${smoke_output}" in
  *SMOKE_OK*) : ;;
  *) die "冒烟测试输出异常，latest 未提升：${smoke_output}" ;;
esac

# 镜像已在上一步 pull 到本地，可以直接读 config 里的 label
label_version="$(docker image inspect \
  --format '{{index .Config.Labels "org.opencontainers.image.version"}}' \
  "${IMAGE}:${STAMP}" 2>/dev/null || true)"
[ "${label_version}" = "${STAMP}" ] \
  || die "OCI label 校验失败：org.opencontainers.image.version=${label_version:-<空>}，期望 ${STAMP}"

# ---------- 11. 提升可变标签（冒烟之后才动） ----------
# 顺序固定 minor 在前、latest 最后：minor 失败时 latest 一定还指向旧产物。
for tag in "${MINOR}" latest; do
  create_tag_with_retry "${IMAGE}:${tag}" "${IMAGE}:${STAMP}" \
    || die "提升 ${tag} 失败（已重试 3 次）"
  info "提升 ${IMAGE}:${tag} → ${STAMP}"
done

# ---------- 11.5 可选：同步到 Docker Hub（凭据齐全才推） ----------
# GHCR 仍是主仓库，注册成功与否不影响 GHCR 发布；只有两个 secret 都配置了才推。
# 复用 imagetools create 逐标签复制 GHCR 上已存在的同名标签：不重新构建、不下载层，
# 目标与源的多架构 digest 一致。源标签不存在时跳过，保持 Docker Hub 与 GHCR 同构
# （浏览器镜像 minor/latest 受基座对齐门禁约束，不能凭空造标签）。失败必须 die：
# 凭据配错却静默成功更糟。
mirror_to_dockerhub() ( # $1=标签名
  tag=$1
  create_tag_with_retry "${DOCKERHUB_IMAGE}:${tag}" "${IMAGE}:${tag}"
)
DOCKERHUB_IMAGE="${DOCKERHUB_IMAGE:-}"
DOCKERHUB_PUSHED="false"
if [ -n "${DOCKERHUB_USERNAME:-}" ] && [ -n "${DOCKERHUB_TOKEN:-}" ]; then
  [ -n "${DOCKERHUB_IMAGE}" ] || die "已配置 Docker Hub 凭据但缺少 DOCKERHUB_IMAGE（workflow 的 env 里设置）"
  info "登录 Docker Hub（${DOCKERHUB_USERNAME}）"
  printf '%s' "${DOCKERHUB_TOKEN}" \
    | docker login -u "${DOCKERHUB_USERNAME}" --password-stdin \
    || die "docker login Docker Hub 失败"
  # 8 个单平台标签 + 多架构 + minor + latest 全部对齐，Docker Hub 与 GHCR 同构
  HUB_TAGS="${STAMP} ${MINOR} latest"
  for arch in ${ALL_ARCHES}; do
    HUB_TAGS="${HUB_TAGS} ${STAMP}-linux-${arch}"
  done
  for tag in ${HUB_TAGS}; do
    if ! docker buildx imagetools inspect "${IMAGE}:${tag}" >/dev/null 2>&1; then
      info "GHCR 上无 ${IMAGE}:${tag}，Docker Hub 跳过该标签"
      continue
    fi
    mirror_to_dockerhub "${tag}" \
      || die "同步 ${DOCKERHUB_IMAGE}:${tag} 到 Docker Hub 失败（已重试 3 次）"
    info "Docker Hub ${DOCKERHUB_IMAGE}:${tag} ← ${IMAGE}:${tag}"
  done
  DOCKERHUB_PUSHED="true"
else
  info "DOCKERHUB_USERNAME / DOCKERHUB_TOKEN 未配置，跳过 Docker Hub（仅 GHCR）"
fi

# ---------- 12. 汇总元数据 ----------
# 单平台压缩体积（字节）。只对「镜像清单」求和：layers 之和 + config，
# 与 docker pull 实际下载量一致。解析失败输出 -1（不输出假的小数字）。
image_size_bytes() ( # $1=架构 key
  ref=$1
  arch=$2
  bytes=""
  digest="$(manifest_digest_for "${ref}" "$(arch_for "${arch}")" "$(variant_for "${arch}")")"
  if [ -z "${digest}" ]; then
    printf '警告: 未取到 linux/%s 的清单 digest，体积记为 unknown\n' "${arch}" >&2
    printf '%s\n' "-1"
    return 0
  fi
  raw="$(docker buildx imagetools inspect "${ref%@*}@${digest}" --raw 2>/dev/null || true)"
  case "${raw}" in
    *'"layers"'*) : ;;
    *)
      printf '警告: linux/%s 取到的不是镜像清单（无 layers 字段），体积记为 unknown\n' "${arch}" >&2
      printf '%s\n' "-1"
      return 0
      ;;
  esac
  if command -v jq >/dev/null 2>&1; then
    bytes="$(printf '%s' "${raw}" \
      | jq -r '(([.layers[].size] | add) // 0) + (.config.size // 0)' 2>/dev/null || true)"
  fi
  case "${bytes:-}" in
    '' | *[!0-9]*)
      bytes="$(printf '%s' "${raw}" \
        | grep -o '"size":[[:space:]]*[0-9]\+' | grep -o '[0-9]\+' \
        | awk '{s+=$1} END{print s+0}')"
      ;;
  esac
  if [ "${bytes:-0}" -lt "${MIN_IMAGE_BYTES}" ]; then
    printf '警告: linux/%s 体积解析结果异常（%s 字节），记为 unknown\n' "${arch}" "${bytes:-0}" >&2
    printf '%s\n' "-1"
    return 0
  fi
  printf '%s\n' "${bytes}"
)

image_size_mb() ( # $1=镜像引用 $2=架构 key
  bytes="$(image_size_bytes "$1" "$2")"
  awk -v b="${bytes:--1}" \
    'BEGIN{ if (b < 0) print "unknown"; else printf "%.1fMB", b/1048576 }'
)

DIGEST_SHORT="$(printf '%s' "${INDEX_DIGEST#sha256:}" | cut -c1-12)"

# 8 个平台各自记一份体积：image_size / image_size_arm64 是既有 key（徽章在用），
# 其余平台汇总进 image_sizes，避免元数据 key 数量随架构增长而爆开。
SIZE_AMD64="unknown"
SIZE_ARM64="unknown"
IMAGE_SIZES=""
SET_SEP=""
for arch in ${ALL_ARCHES}; do
  mb="$(image_size_mb "${IMAGE}:${STAMP}" "${arch}")"
  IMAGE_SIZES="${IMAGE_SIZES}${SET_SEP}${arch}=${mb}"
  SET_SEP=" "
  case "${arch}" in
    amd64) SIZE_AMD64="${mb}" ;;
    arm64) SIZE_ARM64="${mb}" ;;
  esac
done

# 构建元数据落盘：workflow 的「写入运行摘要」「上传构建元数据」两步读这个文件
mkdir -p "$(dirname "${ANNOTATION_FILE}")"
cat >"${ANNOTATION_FILE}" <<EOF
{
  "image_ref": "${IMAGE}",
  "image_digest": "${INDEX_DIGEST:-unknown}",
  "image_digest_short": "${DIGEST_SHORT:-unknown}",
  "image_version": "${STAMP}",
  "alpine_version": "${ALPINE_REAL}",
  "base_image": "alpine:${ALPINE_REF}",
  "base_digest": "${BASE_DIGEST}",
  "image_size": "${SIZE_AMD64}",
  "image_size_arm64": "${SIZE_ARM64}",
  "image_sizes": "${IMAGE_SIZES}",
  "apk_index_digest": "${APK_INDEX_DIGEST}",
  "cache": "${CACHE}",
  "built_at": "${BUILT_AT}",
  "source_date": "${BUILD_DATE}",
  "revision": "${VCS_REF}",
  "dockerhub_image": "${DOCKERHUB_IMAGE}",
  "dockerhub_pushed": "${DOCKERHUB_PUSHED}"
}
EOF

# 交给后续步骤（step outputs）：workflow 里给这一步加 id 即可引用
if [ -n "${GITHUB_OUTPUT:-}" ]; then
  {
    printf 'image_version=%s\n' "${STAMP}"
    printf 'image_digest=%s\n' "${INDEX_DIGEST:-unknown}"
    printf 'alpine_version=%s\n' "${ALPINE_REAL}"
  } >>"${GITHUB_OUTPUT}"
fi

info "digest  ${INDEX_DIGEST:-unknown}"
info "size    ${IMAGE_SIZES}"
info "元数据  ${ANNOTATION_FILE}"

echo "=============================="
echo "🎉 构建完成 ${IMAGE}:${STAMP}"
echo "=============================="
