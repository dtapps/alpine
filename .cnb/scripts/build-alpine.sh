#!/bin/sh
# ===================================================================
# 两阶段构建并推送 Alpine 基础镜像（CNB）
#
#   STAGE=build → 在原生 Runner 上构建单架构镜像并推 <alpine 版本>-linux-<arch>
#   STAGE=merge → 把两份单架构清单合成多架构 <alpine 版本>，冒烟通过后提升
#                 <major.minor> / latest，并写元数据
#
# 设计约束（改之前先读，五条互相牵制）：
#   1. CNB 侧只产 amd64 / arm64 两个原生架构：CNB 的 dockerd 在非特权容器里，
#      注册不了 binfmt（`docker run --privileged` 会被 runc 拒在挂 sysfs 那步），
#      ppc64le / riscv64 / s390x 等架构跑不起来。其余平台由 GitHub 侧产出
#      （那边有真 QEMU，覆盖上游 alpine 官方镜像的全部 8 个架构）。
#      单平台标签就是各自的构建产物，多架构 <版本> 由 merge 把两份清单拼成一个 index。
#      层缓存按架构拆开（buildcache-<arch>），否则两条并行 pipeline 会互相覆盖。
#   2. 基座跟随上游：Dockerfile 的 ARG ALPINE_VERSION 默认 latest，定时任务
#      每天重建就能吃到新补丁甚至新小版本；具体版本由脚本解析成 3.25.1 这种
#      确定值，写进标签与 OCI label，标签名因此永远是可读的 alpine 版本号。
#   3. 标签就是 alpine 版本号（不加日期）：先推 <版本>，冒烟通过后才提升 latest / minor。
#      同名标签每天被覆盖，历史只能靠元数据里的 digest 追；冒烟失败时 latest / minor 不动。
#   4. 必须 source 执行：##[set-output] 与 export 只在当前 shell 生效，
#      用 `sh build-alpine.sh` 跑会静默丢掉这两件事。
#   5. registry 缓存按「上游是否真的变了」失效：装包层的缓存键里带 APK 索引
#      指纹（apk update 后对 APKINDEX 求 sha256）。索引不变就命中；任何包升级
#      就重跑 apk add。每日 cron 仍然检查上游，但没变化时不再白装一遍。
#      CACHE=off 可退回全量重建。
#
# 依赖：docker buildx（CNB services: docker 自带）、jq 可选（体积精确求和）。
# ===================================================================

set -eu

# ---------- 常量 ----------
# 路径写死，不从环境变量读：CI 上曾出现过 `sed: can't read "${DOCKERFILE:-...}"`,
# 原因是脚本被当成 import 处理时 ${...} 被改写成了字面量。这一行现在没有任何
# 变量引用，谁来改写都影响不到它。
DOCKERFILE=".cnb/docker/Dockerfile.alpine"
STAGE="${STAGE:-}"
ARCH="${ARCH:-}"
EPOCH_DATE="1970-01-01T00:00:00Z"
# 1 MiB：正常 alpine 派生镜像不可能低于此值，低于说明拿到的不是镜像清单
MIN_IMAGE_BYTES=1048576
# registry 缓存：每个镜像用自己的 <镜像>:buildcache-<arch>，不和其他镜像/架构共用
CACHE_REF_SUFFIX="buildcache"
CACHE_MODE="min"

# ---------- 输出助手 ----------
info() { printf '  %s\n' "$*"; }
warn() { printf '警告: %s\n' "$*" >&2; }
_selfcheck=ok
die() {
  printf '错误: %s\n' "$*" >&2
  exit 1
}

# ---------- 自检：脚本必须原样到达 runner ----------
# CI 上出过一次事故：脚本被当作 import 处理，文件里的 ${...} 被改写成带引号的
# 字面量，导致 `sed` 拿到的是 `"${DOCKERFILE:-...}"` 这种字符串。这里用一个带
# 默认值的展开做探针：真被改写了就立刻停下并指路，而不是等某个下游命令报怪错。
case "${_selfcheck:-missing}" in
  ok) : ;;
  *) die '脚本被外部改写：${...} 没有正常展开（检查 .cnb.yml 的 imports 是否又引入了本脚本）' ;;
esac

# ---------- 阶段与目标架构 ----------
# 同一个事件并行起三条 pipeline：amd64 Runner 构建一组架构、arm64 Runner 构建
# 另一组，merge 用 cnb:await 等两个 key 就绪后再合并，所以这里必须按 STAGE 分流。
case "${STAGE}" in
  build | merge) : ;;
  *) die "STAGE 只接受 build / merge，收到：${STAGE:-空}" ;;
esac

# ---------- 目标架构 ----------
# CNB 侧只有 amd64 / arm64 两个原生架构（见文件头第 1 条），其余平台由 GitHub 侧产出。
# key 同时是标签后缀与缓存后缀（<版本>-linux-<key>、buildcache-<key>），
# 与 GitHub 侧同名同义，下游按 <版本>-linux-amd64 / -linux-arm64 取用时两平台一致。
CNB_ARCHES="amd64 arm64"

platform_for() ( # $1=key → buildx --platform
  case "$1" in
    amd64) printf 'linux/amd64\n' ;;
    arm64) printf 'linux/arm64\n' ;;
    *) return 1 ;;
  esac
)

if [ "${STAGE}" = "build" ]; then
  # 一条 pipeline 一个架构：ARCH 是主用法，ARCHES 只是同一套接口的兼容写法
  ARCHES="${ARCHES:-${ARCH:-}}"
  [ -n "${ARCHES}" ] || die "STAGE=build 需要 ARCH=amd64 或 arm64，收到：空"
  for a in ${ARCHES}; do
    platform_for "${a}" >/dev/null \
      || die "CNB 只构建 ${CNB_ARCHES}（收到：${a}；其余平台由 GitHub 侧产出）"
  done
  # shellcheck disable=SC2086 # 这里就是要按空格拆成位置参数
  set -- ${ARCHES}
  PLATFORM="$(platform_for "$1")"
  set --
else
  [ -z "${ARCHES:-}" ] || die "STAGE=merge 不接受 ARCHES（收到：${ARCHES}）"
  ARCH=""
  ARCHES="${CNB_ARCHES}"
  PLATFORM="linux/amd64"
fi

# ---------- CACHE 开关 ----------
# on（默认）：读写 <镜像>:buildcache-<arch>；off：--no-cache 全量重建。
# 缓存解析失败时脚本会自动把本次降级成 off，不会带着空键去读旧缓存。
CACHE="${CACHE:-on}"
case "${CACHE}" in
  on | off) : ;;
  *) die "CACHE 只接受 on / off，收到：${CACHE}" ;;
esac

# ---------- manifest 解析助手 ----------
# 取某平台「镜像清单」的 digest。必须定位到镜像清单本身：
# manifest list / index 没有 layers 字段，对它求体积只会得到几 KB 的假值。
# 单架构产物也可能是普通镜像清单（--provenance=false）：它没有平台列表，
# 自己的 digest 就是该架构的清单 digest。用 mediaType 判断，不要去读不存在
# 的 .Manifest.Manifests 字段（普通清单的 .Manifest 是 Descriptor，会报错）。
# 优先用 jq 解析 JSON（字段缺失不会炸模板），没有 jq 再退回 Go 模板。
# 函数体用子 shell（( )）而非 local：POSIX sh 没有 local。
manifest_digest_for() ( # $1=镜像引用 $2=arch
  ref=$1
  arch=$2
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
      | jq -r --arg a "${arch}" \
        '.[]? | select((.platform.os // "") == "linux" and (.platform.architecture // "") == $a) | .digest' \
      | head -n 1 || true)"
  fi
  if [ -z "${digest}" ]; then
    digest="$(docker buildx imagetools inspect "${ref}" --format \
      "{{range \$m := .Manifest.Manifests}}{{with \$m.Platform}}{{if and (eq .OS \"linux\") (eq .Architecture \"${arch}\")}}{{\$m.Digest}}{{end}}{{end}}{{end}}" \
      2>/dev/null | tr -d '\n' || true)"
  fi
  printf '%s\n' "${digest}"
)

# 单平台压缩体积（字节）。只对「镜像清单」求和：layers 之和 + config，
# 与 docker pull 实际下载量一致。解析失败输出 -1（不输出假的小数字）。
image_size_bytes() ( # $1=架构 key
  arch=$1
  bytes=""
  digest="$(manifest_digest_for "${IMAGE}:${STAMP}" "${arch}")"
  if [ -z "${digest}" ]; then
    printf '警告: 未取到 linux/%s 的清单 digest，体积记为 unknown\n' "${arch}" >&2
    printf '%s\n' "-1"
    return 0
  fi
  raw="$(docker buildx imagetools inspect "${IMAGE}@${digest}" --raw 2>/dev/null || true)"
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
  # 没有 jq（或 jq 解析失败）时回落到 grep：只能扫全文档，靠 1 MiB 门闸兜底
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

image_size_mb() (
  bytes="$(image_size_bytes "$1")"
  awk -v b="${bytes:--1}" \
    'BEGIN{ if (b < 0) print "unknown"; else printf "%.1fMB", b/1048576 }'
)

# ---------- APK 索引指纹 ----------
# 把「当前仓库里有什么包」压缩成一个确定值：apk update 后对 APKINDEX 求 sha256。
# 它进 Dockerfile 装包层的命令文本，于是：
#   索引没变 → 缓存键不变 → 命中；
#   任何包升级 → 索引变化 → 装包层重跑，拿到新包。
# 这比「按天击穿」精确：没变化时不会白装一遍，有变化时也不会漏。
# 解析失败输出空串，调用方据此关闭缓存（宁可全量重建，也不读可能过期的缓存）。
resolve_apk_index_digest() ( # $1=基础镜像引用 $2=是否换成腾讯云源(1/0)
  ref=$1
  mirror=${2:-0}
  docker run --rm --platform "${PLATFORM}" -e "MIRROR=${mirror}" "${ref}" sh -eu -c '
    if [ "${MIRROR}" = "1" ]; then
      sed -i "s@dl-cdn.alpinelinux.org@mirrors.cloud.tencent.com@g" /etc/apk/repositories
    fi
    apk update >/dev/null 2>&1
    printf "APK_INDEX_DIGEST=%s\n" \
      "$(cat /var/cache/apk/APKINDEX.* 2>/dev/null | sha256sum | cut -d" " -f1)"
  ' 2>/dev/null | sed -n 's/^APK_INDEX_DIGEST=//p' | tail -n 1 | tr -d '[:space:]'
)

# ---------- 0. 环境检查 ----------
: "${CNB_DOCKER_REGISTRY:?缺少环境变量 CNB_DOCKER_REGISTRY}"
: "${CNB_REPO_SLUG_LOWERCASE:?缺少环境变量 CNB_REPO_SLUG_LOWERCASE}"
: "${CNB_TOKEN_USER_NAME:?缺少环境变量 CNB_TOKEN_USER_NAME}"
: "${CNB_TOKEN:?缺少环境变量 CNB_TOKEN}"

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

MERGE_TMP=""
cleanup() {
  heartbeat_stop
  rm -f "$HOMEDIR/.docker/config.json"
  [ -z "${MERGE_TMP}" ] || rm -rf "${MERGE_TMP}"
}
trap cleanup EXIT
heartbeat_start

IMAGE="${CNB_DOCKER_REGISTRY}/${CNB_REPO_SLUG_LOWERCASE}"
# cron 不传 version。用 set +u 临时关掉未定义检查来兜住，而不是写成 ${version:-}：
# 带 :- 的写法在 CI 的 import/模板处理里被改写风险最高。
set +u
version="$version"
set -u

echo "=============================="
echo "🔧 构建多架构基础镜像"
echo "=============================="

# ---------- 1. version 校验 ----------
# 入参只有这几种形态：留空（= 跟随 Dockerfile 默认，即 latest）、latest、
# 3.25 / 3.25.1、3.25.1@sha256:<64 位 hex>。
# 前两种是「每天跟上游」，后两种是「钉住某次」；其它一律拒绝，免得非法值
# 拼进 FROM 或标签名，跑到一半才失败。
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
# 所以先起一个一次性容器，把 alpine:latest 解析成具体版本号。
# digest 取 index 的，写进元数据与 OCI label，用来钉住「这次的最新是哪一份」。
info "解析基座 alpine:${ALPINE_REF} 的实际版本"
ALPINE_REAL="$(docker run --rm --platform "${PLATFORM}" "alpine:${ALPINE_REF}" \
  cat /etc/alpine-release 2>/dev/null | sed 's/-r[0-9]*$//' | tr -d '[:space:]' || true)"
printf '%s' "${ALPINE_REAL}" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+$' \
  || die "无法解析 alpine:${ALPINE_REF} 的版本（得到：${ALPINE_REAL:-空}），检查 Docker 服务与网络"
BASE_DIGEST="$(docker buildx imagetools inspect "alpine:${ALPINE_REF}" \
  --format '{{.Manifest.Digest}}' 2>/dev/null || true)"
[ -n "${BASE_DIGEST}" ] || BASE_DIGEST="unknown"
# 滚动 minor 固定取 major.minor（3.25.1 → 3.25，后续把 3.25 指到最新一次）
MINOR="$(printf '%s' "${ALPINE_REAL}" | cut -d. -f1,2)"

# ---------- 3.5 APK 索引指纹（缓存击穿点） ----------
# 真正解析在第 7 段按架构逐个进行：每个架构的 APKINDEX 是各自独立的一份，
# 必须用自己的那份算缓存键，否则换架构会误命中别的架构的装包层。
# merge 阶段不构建，元数据里写 per-arch 标记（不是某一个架构的指纹，免得误导）。
APK_INDEX_DIGEST="per-arch"

# ---------- 4. 时间戳与标签 ----------
# BUILD_DATE 取最后一次提交时间而非当前时间：同一份源码重复构建出同样的
# config/label，同 STAMP 的两次构建才能逐字节比对。
BUILD_DATE="$(git log -1 --format=%cI 2>/dev/null || true)"
[ -n "${BUILD_DATE}" ] || BUILD_DATE="${EPOCH_DATE}"
# 标签名就是 alpine 的版本号，不加日期：每天重建会覆盖同名标签（3.24.3 → 3.24.3），
# 这是刻意的——alpine 的版本就是产品的版本。代价是「昨天那份」没有标签可指，
# 只能靠元数据里记录的 digest 回查（见第 11 段），所以 built_at 必须每次都写。
STAMP="${ALPINE_REAL}"
VCS_REF="${CNB_COMMIT:-unknown}"
VCS_REF_SHORT="$(printf '%s' "${VCS_REF}" | cut -c1-7)"
# 构建时刻只进元数据，不进镜像：进镜像会让同一份源码每次构建的 config 都不同
BUILT_AT="$(date -u +%Y-%m-%dT%H:%M:%SZ)"

info "ALPINE_REF  ${ALPINE_REF}"
info "ALPINE_REAL ${ALPINE_REAL}"
info "BASE_DIGEST ${BASE_DIGEST}"
info "APK_INDEX   ${APK_INDEX_DIGEST}"
info "CACHE       ${CACHE}"
info "MINOR       ${MINOR}"
info "STAMP       ${STAMP}"
info "BUILD_DATE  ${BUILD_DATE}"
info "VCS_REF     ${VCS_REF}（短 sha ${VCS_REF_SHORT}）"

# ---------- 5. 登录 ----------
info "登录 ${CNB_DOCKER_REGISTRY}"
printf '%s' "${CNB_TOKEN}" \
  | docker login -u "${CNB_TOKEN_USER_NAME}" --password-stdin "${CNB_DOCKER_REGISTRY}" \
  || die "docker login 失败"

# ---------- 6. buildx 自检 ----------
# CNB 的 services: docker 已内置 buildx（单架构构建直接用，不需要 QEMU），不要再
# create --driver docker-container：受限容器里拉不起嵌套 buildkitd，会 bootstrap 失败。
docker buildx version || die "docker buildx 不可用"
docker buildx inspect >/dev/null || die "buildx builder 不可用"

# ---------- 7. 原生单架构构建（STAGE=build） ----------
# 每个架构只构建一次，只推 <版本>-linux-<arch>（arch 是架构表里的 key）；
# 多架构 <版本> 与 MINOR / latest 由 merge 阶段产生，冒烟失败时它们不会动。
# 没有额外的不可变标签：同名标签每天被覆盖，历史只能靠元数据里的 digest 追。
#
# registry 缓存：每个架构写自己的 <镜像>:buildcache-<arch>，mode=min（单阶段构建，
# 所有层都在最终镜像里，min 足够）。并行构建写同一个 ref 会互相覆盖。
# 装包层的缓存键里带 APK_INDEX_DIGEST（按架构解析的 APKINDEX 指纹）：
# 上游没变化时命中，有包升级时重跑 apk add。指纹必须按架构逐个解析。
if [ "${STAGE}" = "build" ]; then
  build_image() (
    mode=$1
    set -- \
      -t "${IMAGE}:${STAMP}-linux-${ARCH}" \
      --platform "${PLATFORM}" \
      --pull \
      --build-arg "ALPINE_VERSION=${ALPINE_REF}" \
      --build-arg "IMAGE_VERSION=${STAMP}" \
      --build-arg "VCS_REF=${VCS_REF}" \
      --build-arg "BUILD_DATE=${BUILD_DATE}" \
      --build-arg "BASE_DIGEST=${BASE_DIGEST}" \
      --build-arg "APK_INDEX_DIGEST=${APK_INDEX_DIGEST}" \
      --build-arg "IMAGE_SOURCE=${CNB_REPO_URL_HTTPS}" \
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

  for arch in ${ARCHES}; do
    ARCH="${arch}"
    PLATFORM="$(platform_for "${ARCH}")"
    APK_INDEX_DIGEST="per-arch"
    if [ "${CACHE}" = "on" ]; then
      info "解析 APK 仓库索引指纹（缓存击穿点，${PLATFORM}）"
      APK_INDEX_DIGEST="$(resolve_apk_index_digest "alpine:${ALPINE_REF}" 1)"
      if [ -z "${APK_INDEX_DIGEST}" ]; then
        warn "APK 索引解析失败（${PLATFORM}），本次关闭缓存（全量重建）"
        CACHE="off"
        APK_INDEX_DIGEST="unknown"
      else
        info "APK_INDEX_DIGEST ${APK_INDEX_DIGEST}"
      fi
    fi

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
  done

  echo "=============================="
  echo "✅ 单架构构建完成 ${IMAGE}:${STAMP}-linux-<arch>（$(printf '%s' "${ARCHES}" | tr ' ' ',')）"
  echo "=============================="
  exit 0
fi

# ---------- 直接挂 manifest（绕开 imagetools create 的 blob 复制） ----------
# CNB 制品库不提供 imagetools create 需要的「把镜像清单当 blob 读」：
# copy sha256:<digest> from <repo>@<digest> ... unexpected EOF 在 0.000s 稳定复现，
# 重试无效。实测 /v2/<repo>/manifests/<digest> 可读（200 + Docker-Content-Digest），
# 所以源与目标同仓库时，只要把这份清单原文 PUT 到新 tag：层 blob 本来就在制品库里，
# 不触发任何 blob 复制，digest 逐字节不变。
REG_HOST="${IMAGE%%/*}"
REPO_PATH="${IMAGE#*/}"
OCI_ACCEPT="application/vnd.oci.image.index.v1+json, application/vnd.oci.image.manifest.v1+json, application/vnd.docker.distribution.manifest.list.v2+json, application/vnd.docker.distribution.manifest.v2+json"
INDEX_MEDIA="application/vnd.oci.image.index.v1+json"
DOCKER_MANIFEST_MEDIA="application/vnd.docker.distribution.manifest.v2+json"

# /v2/ 的 Www-Authenticate 给出 Bearer realm/service，用 docker login 的同一组凭证换 token。
registry_auth() (
  basic="$(printf '%s:%s' "${CNB_TOKEN_USER_NAME}" "${CNB_TOKEN}" | base64 | tr -d '\n')"
  challenge="$(curl -sS -D - -o /dev/null "https://${REG_HOST}/v2/" 2>/dev/null \
    | tr -d '\r' | grep -i '^www-authenticate:' | tail -n 1 || true)"
  realm="$(printf '%s' "${challenge}" | sed -n 's/.*realm="\([^"]*\)".*/\1/p')"
  service="$(printf '%s' "${challenge}" | sed -n 's/.*service="\([^"]*\)".*/\1/p')"
  if [ -z "${realm}" ]; then
    printf 'Authorization: Basic %s\n' "${basic}"
    return 0
  fi
  token="$(curl -sS -H "Authorization: Basic ${basic}" \
    "${realm}?service=${service}&scope=repository:${REPO_PATH}:pull,push" \
    | sed -n 's/.*"token":"\([^"]*\)".*/\1/p' | tr -d '\n' || true)"
  [ -n "${token}" ] || return 1
  printf 'Authorization: Bearer %s\n' "${token}"
)

# $1=目标 tag，$2=源清单引用（tag 或 sha256:digest）；成功时打印写入的 digest。
put_manifest() (
  tag=$1
  src=$2
  body="$(mktemp)"
  hdr="$(mktemp)"
  put_hdr="$(mktemp)"
  auth="$(registry_auth)" || {
    rm -f "${body}" "${hdr}" "${put_hdr}"
    return 1
  }
  if ! curl -fsS -D "${hdr}" -o "${body}" -H "${auth}" -H "Accept: ${OCI_ACCEPT}" \
    "https://${REG_HOST}/v2/${REPO_PATH}/manifests/${src}"; then
    warn "读取源清单 ${src} 失败"
    rm -f "${body}" "${hdr}" "${put_hdr}"
    return 1
  fi
  media="$(tr -d '\r' <"${hdr}" \
    | sed -n 's/^[Cc]ontent-[Tt]ype:[[:space:]]*\([^;[:space:]]*\).*/\1/p' | tail -n 1)"
  want="$(tr -d '\r' <"${hdr}" \
    | sed -n 's/^[Dd]ocker-[Cc]ontent-[Dd]igest:[[:space:]]*\([^[:space:]]*\).*/\1/p' | tail -n 1)"
  [ -n "${media}" ] || media="application/vnd.oci.image.manifest.v1+json"
  if ! curl -fsS -X PUT -D "${put_hdr}" -o /dev/null \
    -H "${auth}" -H "Content-Type: ${media}" --data-binary "@${body}" \
    "https://${REG_HOST}/v2/${REPO_PATH}/manifests/${tag}"; then
    warn "PUT ${tag} 失败（源 ${src}，Content-Type ${media}）"
    rm -f "${body}" "${hdr}" "${put_hdr}"
    return 1
  fi
  got="$(tr -d '\r' <"${put_hdr}" \
    | sed -n 's/^[Dd]ocker-[Cc]ontent-[Dd]igest:[[:space:]]*\([^[:space:]]*\).*/\1/p' | tail -n 1)"
  if [ -n "${want}" ] && [ -n "${got}" ] && [ "${want}" != "${got}" ]; then
    warn "PUT ${tag} 后 digest 不一致：${want} → ${got}"
    rm -f "${body}" "${hdr}" "${put_hdr}"
    return 1
  fi
  printf '%s\n' "${want:-unknown}"
  rm -f "${body}" "${hdr}" "${put_hdr}"
)

# 把本地文件当清单原文 PUT 到 $1，成功时打印写入的 digest。
put_manifest_body() (
  tag=$1
  body=$2
  media=$3
  hdr="$(mktemp)"
  auth="$(registry_auth)" || {
    rm -f "${hdr}"
    return 1
  }
  if ! curl -fsS -X PUT -D "${hdr}" -o /dev/null \
    -H "${auth}" -H "Content-Type: ${media}" --data-binary "@${body}" \
    "https://${REG_HOST}/v2/${REPO_PATH}/manifests/${tag}"; then
    warn "PUT ${tag} 失败（Content-Type ${media}）"
    rm -f "${hdr}"
    return 1
  fi
  got="$(tr -d '\r' <"${hdr}" \
    | sed -n 's/^[Dd]ocker-[Cc]ontent-[Dd]igest:[[:space:]]*\([^[:space:]]*\).*/\1/p' | tail -n 1)"
  rm -f "${hdr}"
  printf '%s\n' "${got:-unknown}"
)

# $1=架构 key → 输出多架构 index 里的一条 descriptor（带 platform）。
# 单架构产物可能是 index（带 attestation），也可能是普通清单，统一先用
# manifest_digest_for 定位到该架构的镜像清单，再取它的 mediaType 与字节数：
# 这样多架构 index 里只有镜像清单条目，不会嵌套 index。
manifest_entry() (
  arch=$1
  digest="$(manifest_digest_for "${IMAGE}:${STAMP}-linux-${arch}" "${arch}")"
  [ -n "${digest}" ] \
    || {
      warn "找不到 ${IMAGE}:${STAMP}-linux-${arch} 的 $(platform_for "${arch}") 清单"
      return 1
    }
  body="$(mktemp)"
  hdr="$(mktemp)"
  auth="$(registry_auth)" || {
    rm -f "${body}" "${hdr}"
    return 1
  }
  if ! curl -fsS -D "${hdr}" -o "${body}" -H "${auth}" -H "Accept: ${OCI_ACCEPT}" \
    "https://${REG_HOST}/v2/${REPO_PATH}/manifests/${digest}"; then
    warn "读取 ${digest} 失败"
    rm -f "${body}" "${hdr}"
    return 1
  fi
  media="$(tr -d '\r' <"${hdr}" \
    | sed -n 's/^[Cc]ontent-[Tt]ype:[[:space:]]*\([^;[:space:]]*\).*/\1/p' | tail -n 1)"
  [ -n "${media}" ] || media="application/vnd.oci.image.manifest.v1+json"
  size="$(wc -c <"${body}" | tr -d '[:space:]')"
  rm -f "${body}" "${hdr}"
  printf '{"mediaType":"%s","digest":"%s","size":%s,"platform":{"architecture":"%s","os":"linux"}}' \
    "${media}" "${digest}" "${size}" "${arch}"
)

# ---------- 8. 合并多架构清单（STAGE=merge） ----------
# 两条 build pipeline 的产物已经在制品库里，这里只拼一份几 KB 的 index 再 PUT，
# 不复制任何层 blob。STAMP 在 merge 阶段重新解析一次：三条 pipeline 同时启动，
# 基座同一个 latest（或同一个 version 入参）解析出的版本一致；万一上游恰好在
# 两次解析之间换版，下面会因找不到对应的单架构标签而明确失败，不会合出坏清单。
info "合并 ${IMAGE}:${STAMP}（$(printf '%s' "${ARCHES}" | tr ' ' ',')）"
ENTRIES=""
ENTRY_COUNT=0
DOCKER_CHILD_COUNT=0
SET_SEP=""
for arch in ${ARCHES}; do
  entry="$(manifest_entry "${arch}")" \
    || die "读取 ${IMAGE}:${STAMP}-linux-${arch} 清单失败（$(platform_for "${arch}") 构建可能未完成）"
  info "  ${arch} ${entry}"
  ENTRIES="${ENTRIES}${SET_SEP}${entry}"
  SET_SEP=","
  ENTRY_COUNT=$((ENTRY_COUNT + 1))
  case "${entry}" in
    *"${DOCKER_MANIFEST_MEDIA}"*) DOCKER_CHILD_COUNT=$((DOCKER_CHILD_COUNT + 1)) ;;
  esac
done

# 外层清单的 mediaType 跟子清单走：所有架构都是 Docker v2 镜像清单时写 manifest list，
# 其余写 OCI index —— 与 GitHub 侧 imagetools create 的判定一致，不产出
# 「OCI index 指向 Docker v2 子清单」这种混合形状。
if [ "${DOCKER_CHILD_COUNT}" -eq "${ENTRY_COUNT}" ]; then
  INDEX_MEDIA="application/vnd.docker.distribution.manifest.list.v2+json"
fi

MERGE_TMP="$(mktemp -d)"
{
  printf '{"schemaVersion":2,"mediaType":"%s","manifests":[' "${INDEX_MEDIA}"
  printf '%s' "${ENTRIES}"
  printf ']}\n'
} >"${MERGE_TMP}/index.json"

put_manifest_body "${STAMP}" "${MERGE_TMP}/index.json" "${INDEX_MEDIA}" >/dev/null \
  || die "合并 ${IMAGE}:${STAMP} 失败（Registry API PUT）"
# digest 统一从制品库读回来：PUT 响应里没有 Docker-Content-Digest 时不会拿到 unknown。
INDEX_DIGEST="$(docker buildx imagetools inspect "${IMAGE}:${STAMP}" \
  --format '{{.Manifest.Digest}}' 2>/dev/null || true)"
[ -n "${INDEX_DIGEST}" ] || die "合并 ${IMAGE}:${STAMP} 后读不到 digest"
# 逐条核对：两个架构都必须真的出现在合并后的 index 里，否则下游按该平台拉取会落空
for arch in ${ARCHES}; do
  [ -n "$(manifest_digest_for "${IMAGE}:${STAMP}" "${arch}")" ] \
    || die "合并后的 ${IMAGE}:${STAMP} 缺少 $(platform_for "${arch}") 条目"
done
info "合并完成 ${IMAGE}:${STAMP} ← ${INDEX_DIGEST}（${ENTRY_COUNT} 个平台）"

# ---------- 9. 冒烟测试（amd64，只跑一次） ----------
# 六项断言：基座版本、时区、源配置（腾讯云 main + community 两行）、八个命令可用性、OCI 版本标签。
# 先显式 pull：buildx --push 只把镜像推进制品库，本地没有；让 `docker run` 隐式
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

# ---------- 10. 提升可变标签（冒烟之后才动） ----------
# 顺序固定 minor 在前、latest 最后：minor 失败时 latest 一定还指向旧产物。
# 只有这两个标签是「移动」的，${STAMP} 在 merge 阶段已经写好。
# 注意：冒烟失败时 ${STAMP} 指向的是这份坏产物（没有临时标签可以退回），
# 但 latest / MINOR 不会动，下游按这两个标签拉取不受影响。
for tag in "${MINOR}" latest; do
  put_manifest "${tag}" "${STAMP}" \
    || die "提升 ${tag} 失败（Registry API PUT）"
  info "提升 ${IMAGE}:${tag} → ${STAMP}"
done

# ---------- 11. 汇总元数据 ----------
INDEX_DIGEST="$(docker buildx imagetools inspect "${IMAGE}:${STAMP}" \
  --format '{{.Manifest.Digest}}' 2>/dev/null || true)"
DIGEST_SHORT="$(printf '%s' "${INDEX_DIGEST#sha256:}" | cut -c1-12)"
# 每个入 index 的平台各记一份体积：image_size / image_size_arm64 是既有 key（徽章在用），
# 两个平台各记一份体积：image_size / image_size_arm64 是既有 key（徽章在用），
# image_sizes 是同一份数据的合并写法，便于一眼看全。
SIZE_AMD64="unknown"
SIZE_ARM64="unknown"
IMAGE_SIZES=""
SET_SEP=""
for arch in ${ARCHES}; do
  mb="$(image_size_mb "${arch}")"
  IMAGE_SIZES="${IMAGE_SIZES}${SET_SEP}${arch}=${mb}"
  SET_SEP=" "
  case "${arch}" in
    amd64) SIZE_AMD64="${mb}" ;;
    arm64) SIZE_ARM64="${mb}" ;;
  esac
done

# 已装软件包版本（全部）：写进元数据，构建公告用它做版本 diff。
# 直接读 apk 数据库（/lib/apk/db/installed）而不是 apk info：P:/V: 两行就是
# 包名与版本，输出格式不随 apk-tools 版本变化。
APK_VERSIONS="$(docker run --rm --platform linux/amd64 "${IMAGE}:${STAMP}" \
  awk -F: '
    /^P:/ { p = substr($0, 3); v = ""; next }
    /^V:/ { v = substr($0, 3); if (p != "" && v != "") print p "=" v; p = "" }
  ' /lib/apk/db/installed 2>/dev/null \
  | sort | tr '\n' ' ' | sed 's/[[:space:]]*$//' || true)"
[ -n "${APK_VERSIONS}" ] || APK_VERSIONS="unknown"

# 向 CNB Stage Result 输出变量（必须 source 才生效）
# interior_version 保留旧名（=解析出来的 alpine 版本，兼容既有文档），image_version 是本产物
printf '##[set-output interior_version=%s]\n' "${ALPINE_REAL}"
printf '##[set-output image_version=%s]\n' "${STAMP}"
export INTERIOR_VERSION="${ALPINE_REAL}"
export IMAGE_VERSION="${STAMP}"

# 元数据 key 只允许 0-9a-zA-Z_-，value 不允许含换行，故这里只放单行值
mkdir -p .cnb
cat >.cnb/annotation.json <<EOF
{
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
  "apk_versions": "${APK_VERSIONS}",
  "cache": "${CACHE}",
  "built_at": "${BUILT_AT}",
  "source_date": "${BUILD_DATE}"
}
EOF

info "digest  ${INDEX_DIGEST:-unknown}"
info "size    ${IMAGE_SIZES}"
case "${APK_VERSIONS}" in
  unknown) info "软件包  读取失败（记为 unknown）" ;;
  *) info "软件包  $(printf '%s' "${APK_VERSIONS}" | tr ' ' '\n' | awk 'NF { n++ } END { print n + 0 }') 个" ;;
esac
info "元数据  .cnb/annotation.json"

echo "=============================="
echo "🎉 构建完成 ${IMAGE}:${STAMP}"
echo "=============================="
