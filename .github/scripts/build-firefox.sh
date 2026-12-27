#!/bin/sh
# ===================================================================
# GitHub Actions 专用（build-firefox 工作流）：两阶段构建并推送
# Firefox 镜像到 GHCR
#
#   STAGE=build  → 在原生 Runner 上构建并推送单架构镜像：
#                  ghcr.io/<owner>/<repo>/firefox:<alpine 版本>-linux-<arch>
#   STAGE=merge  → 合并 amd64 / arm64 为一个多架构清单：
#                  ghcr.io/<owner>/<repo>/firefox:<alpine 版本>，
#                  再校验单平台标签、冒烟、按基座对齐门禁提升 <major.minor> / latest
#
# 这是 .cnb/scripts/build-firefox.sh 的 GitHub 侧副本：两个平台有意各留一份，
# 不互相引用。与 CNB 版的差异只在平台胶水、构建方式与缓存后端：
#   · 地址与身份从 Actions 内置变量派生（IMAGE ← ghcr.io + GITHUB_REPOSITORY，
#     REGISTRY_USER ← GITHUB_ACTOR，REVISION ← GITHUB_SHA，IMAGE_SOURCE ←
#     https://github.com/<GITHUB_REPOSITORY>），不再读 CNB_* 变量；
#   · 原生 linux/amd64、linux/arm64 Runner 各建一个架构，merge job 合并清单
#     （CNB 在单个 amd64 Runner 上用 buildx + QEMU）；
#   · 层缓存用 registry 缓存（type=registry，<镜像>:buildcache-<arch>）；
#   · 元数据写 .github/annotation-firefox.json（供 Step Summary / artifact），
#     不再写 CNB annotation；同时把结果写进 GITHUB_OUTPUT。
#
# 产物路径：<IMAGE>，默认 ghcr.io + GITHUB_REPOSITORY（转小写）+ /firefox；
# 显式传 IMAGE 可覆盖（fork、本地复跑、试推）。
#
# 标签与 Alpine 基础镜像同一套契约 —— 版本号来自基座，不是入参：
#   <alpine 版本> / <major.minor> / latest / <版本>-linux-{amd64,arm64}
#
# 设计约束（改之前先读，七条互相牵制）：
#   1. 镜像必须挂在 <repo>/firefox 这个子路径下：同一命名空间下还有 Alpine
#      基础镜像（<repo>），firefox 若推到 <repo> 会把它的 latest 顶掉。
#   2. 必须 source 执行：GITHUB_OUTPUT 与 export 只在当前 shell 生效。
#   3. 基座是本仓库构建的 Alpine 基础镜像：按 version 选 <repo>:latest /
#      :3.25 / :3.25.1，进容器读 /etc/alpine-release 得到实际版本，再钉住
#      <repo>:<实际版本> 的 digest。找不到就失败，不会退回官方 alpine。
#   4. latest / minor 只在基座对应标签已指向同一 digest 时提升，Firefox
#      永远不会跑到基座前面。
#   5. registry 缓存按「上游是否真的变了」失效：装包层的缓存键里带 APK 索引
#      指纹（apk update 后对 APKINDEX 求 sha256）。索引不变就命中；任何包升级
#      就重跑 apk add。每日 cron 仍然检查上游，但没变化时不再白装数百 MB。
#      缓存 ref 按架构拆成 <镜像>:buildcache-<arch>，两个原生 Runner 并行写时
#      不会互相覆盖。CACHE=off 可退回全量重建。
#   6. build 阶段只推 <版本>-linux-<arch>；合并、冒烟、提升全部在 merge 阶段，
#      冒烟失败时多架构 <版本> / latest / minor 都不会动。
#   7. 变体不再发布；需要中文字体或 geckodriver 时自行用 WITH_CJK=1 /
#      WITH_GECKODRIVER=1 派生。
#
# 依赖：docker buildx（setup-buildx-action 提供）、jq 可选、git 可选。
# ===================================================================
set -eu

# ---------- 常量 ----------
DOCKERFILE=".github/docker/Dockerfile.firefox"
STAGE="${STAGE:-}"
ARCH="${ARCH:-}"
MIN_IMAGE_BYTES=1048576
EPOCH_DATE="1970-01-01T00:00:00Z"
ANNOTATION_FILE=".github/annotation-firefox.json"
# registry 缓存：每个镜像用自己的 <镜像>:buildcache-<arch>，不和上游/下游共用
CACHE_REF_SUFFIX="buildcache"
CACHE_MODE="min"
# 基座由另一条 workflow 产出：手动触发时最多等 5 分钟（20 × 15s）
BASE_WAIT_ATTEMPTS=20
BASE_WAIT_SECONDS=15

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
# 只列上游 Alpine 真的发布了 firefox 包的架构（v3.25 实测）：
#   chromium 只有 x86_64 / aarch64，firefox 还多 x86（386）与 ppc64le；
#   armv7 / armhf / riscv64 / s390x 上游没有 firefox 包，加了也构建不出来。
# key 同时是标签后缀与缓存后缀（<版本>-linux-<key>、buildcache-<key>），只能含标签允许字符。
ALL_ARCHES="amd64 arm64 386 ppc64le"

platform_for() ( # $1=key → buildx --platform
  case "$1" in
    amd64) printf 'linux/amd64\n' ;;
    arm64) printf 'linux/arm64\n' ;;
    386) printf 'linux/386\n' ;;
    ppc64le) printf 'linux/ppc64le\n' ;;
    *) return 1 ;;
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
# merge 阶段在 amd64 上跑。非原生架构（386 / ppc64le）由 workflow 注册 QEMU 后模拟。
RUN_PLATFORM="${PLATFORM}"

# ---------- manifest / 体积助手 ----------
manifest_digest_for() ( # $1=镜像引用 $2=arch
  ref=$1
  arch=$2
  # 单架构产物是普通镜像清单（--provenance=false）：它没有平台列表，
  # 自己的 digest 就是该架构的清单 digest。用 mediaType 判断，不要去读
  # 不存在的 .Manifest.Manifests 字段（普通清单的 .Manifest 是 Descriptor）。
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

image_size_bytes() ( # $1=镜像引用 $2=arch
  ref=$1
  arch=$2
  bytes=""
  digest="$(manifest_digest_for "${ref}" "${arch}")"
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

image_size_mb() ( # $1=镜像引用 $2=arch
  bytes="$(image_size_bytes "$1" "$2")"
  awk -v b="${bytes:--1}" \
    'BEGIN{ if (b < 0) print "unknown"; else printf "%.1fMB", b/1048576 }'
)

# ---------- APK 索引指纹 ----------
# 把「当前仓库里有什么包」压缩成一个确定值：apk update 后对 APKINDEX 求 sha256。
# 它进 Dockerfile 装包层的命令文本，于是：
#   索引没变 → 缓存键不变 → 命中；
#   任何包升级 → 索引变化 → 装包层重跑，拿到新包。
# 这比「按天击穿」精确：没变化时不会白装整套图形栈，有变化时也不会漏。
# 基座是本仓库构建的 Alpine 镜像，repositories 已经是官方源，不再改镜像源。
# 解析失败输出空串，调用方据此关闭缓存（宁可全量重建，也不读可能过期的缓存）。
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
# GitHub 侧优先从 Actions 内置变量派生，不把 ghcr.io/<owner>/<repo>/firefox 写死。
#   IMAGE          ← ghcr.io + GITHUB_REPOSITORY（转小写）+ /firefox
#   REGISTRY_USER  ← GITHUB_ACTOR
#   REVISION       ← GITHUB_SHA
#   IMAGE_SOURCE   ← https://github.com/<GITHUB_REPOSITORY>
# 显式传同名变量可覆盖（fork、本地复跑、试推时用）。
: "${REGISTRY_TOKEN:?缺少环境变量 REGISTRY_TOKEN（workflow 里传 secrets.GITHUB_TOKEN）}"

version="${version:-}"
expected_firefox_major="${expected_firefox_major:-}"
_slug="$(printf '%s' "${GITHUB_REPOSITORY:-}" | tr '[:upper:]' '[:lower:]')"
REGISTRY_USER="${REGISTRY_USER:-${GITHUB_ACTOR:-}}"
REVISION="${REVISION:-${GITHUB_SHA:-unknown}}"
IMAGE_SOURCE="${IMAGE_SOURCE:-https://github.com/${GITHUB_REPOSITORY:-}}"

[ -n "${REGISTRY_USER}" ] || die "无法确定 REGISTRY_USER：请在 GitHub Actions 里运行（GITHUB_ACTOR 自动可用），或显式传 REGISTRY_USER"

# 镜像名：优先用显式传入的 IMAGE，否则从 GITHUB_REPOSITORY 派生并挂在 /firefox 下
if [ -z "${IMAGE:-}" ]; then
  [ -n "${_slug}" ] || die "无法确定 IMAGE：请在 GitHub Actions 里运行（GITHUB_REPOSITORY 自动可用），或显式传 IMAGE=ghcr.io/<owner>/<repo>/firefox"
  IMAGE="ghcr.io/${_slug}/firefox"
fi
case "${IMAGE}" in
  *//* | */) die "IMAGE 含空路径段：${IMAGE}" ;;
esac
# 镜像路径：Alpine 基础镜像占据 <repo>，firefox 挂在子路径下
case "${IMAGE}" in
  */firefox) : ;;
  *) die "镜像路径异常：${IMAGE}（必须以 /firefox 结尾，否则会顶掉 Alpine 基础镜像的标签）" ;;
esac
case "${IMAGE}" in
  */*/*/*) : ;;
  *) die "IMAGE 必须形如 ghcr.io/<owner>/<repo>/firefox，收到：${IMAGE}" ;;
esac
case "${IMAGE_SOURCE}" in
  *://*) : ;;
  *) die "无法确定 IMAGE_SOURCE（得到：${IMAGE_SOURCE:-空}）：请在 GitHub Actions 里运行，或显式传 IMAGE_SOURCE=https://github.com/<owner>/<repo>" ;;
esac

REGISTRY="${IMAGE%%/*}"
case "${REGISTRY}" in
  *.* | localhost) : ;;
  *) die "IMAGE 必须带 registry 前缀（如 ghcr.io/<owner>/<repo>/firefox），收到：${IMAGE}" ;;
esac
case "${IMAGE}" in
  *[A-Z]*) die "IMAGE 不能含大写字母：${IMAGE}" ;;
esac

# 基座仓库：Alpine 基础镜像与 firefox 是同一命名空间下的父子路径
BASE_REPO="${IMAGE%/firefox}"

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

version=$(printf '%s' "${version}" | tr -d '[:space:]')
version=$(printf '%s' "${version}" | sed 's/[^[:print:]]//g')
[ -n "${version}" ] || version="latest"

echo "=============================="
if [ "${STAGE}" = "build" ]; then
  echo "🔧 构建单架构 Firefox 镜像（GHCR / linux-${ARCH}）"
else
  echo "🔗 合并多架构清单并发布 Firefox 镜像（GHCR）"
fi
echo "=============================="
info "IMAGE     ${IMAGE}"
if [ -n "${ARCH}" ]; then info "ARCH      ${ARCH}"; fi
info "version   ${version}（Alpine 版本；latest = 跟随基座 latest）"
info "SOURCE    ${IMAGE_SOURCE}"

# ---------- 1. version 校验 ----------
# 只接受 latest 或 3.24 / 3.24.3 这类 Alpine 版本号；Firefox 版本号一律拒绝。
# 不接受 digest：本仓库的基座标签是 <repo>:<实际版本>，上游 alpine 的 digest
# 与本仓库产物的 digest 不是同一个值。
if [ "${version}" != "latest" ]; then
  printf '%s' "${version}" | grep -Eq '^[0-9]+\.[0-9]+(\.[0-9]+)?$' \
    || die "version 只接受 latest / 3.24 / 3.24.3，收到：${version}（这里填的是 Alpine 版本，不是 Firefox 版本）"
fi

# ---------- 1.5 可选的 Firefox 主版本断言覆盖 ----------
# 输入 expected_firefox_major：留空 = 用 Dockerfile 里的 EXPECTED_FIREFOX_MAJOR；
# 留空 = 不校验，跟随上游；填 155/156 = 显式确认这次构建的浏览器主版本；
# 填 any = 跳过断言。
# 注意它不是「装指定版本的 Firefox」：firefox 包由 Alpine 分支仓库决定，
# 仓库里只保留当前版本的 apk，指定旧版本会直接装不上。
expected_firefox_major=$(printf '%s' "${expected_firefox_major}" | tr -d '[:space:]')
EXPECTED_ARG=""
if [ -n "${expected_firefox_major}" ]; then
  if [ "${expected_firefox_major}" != "any" ]; then
    printf '%s' "${expected_firefox_major}" | grep -Eq '^[0-9]+$' \
      || die "expected_firefox_major 只接受主版本号（如 155）或 any，收到：${expected_firefox_major}"
  fi
  EXPECTED_ARG="--build-arg EXPECTED_FIREFOX_MAJOR=${expected_firefox_major}"
  info "断言      firefox 主版本 = ${expected_firefox_major}（显式校验）"
else
  info "断言      firefox 主版本 = 不校验（跟随上游）"
fi

# ---------- 2. 登录与构建元数据 ----------
printf '%s' "${REGISTRY_TOKEN}" \
  | docker login -u "${REGISTRY_USER}" --password-stdin "${REGISTRY}" >/dev/null \
  || die "docker login 失败"

# 与 build-alpine.sh 一致：BUILD_DATE 取最后一次提交时间，同一份源码重复构建
# 得到同样的 config/label，便于逐字节比对
BUILD_DATE="$(git log -1 --format=%cI 2>/dev/null || true)"
[ -n "${BUILD_DATE}" ] || BUILD_DATE="${EPOCH_DATE}"
BUILD_REVISION="${REVISION}"

# ---------- 3. buildx 自检 ----------
info "buildx $(docker buildx version 2>/dev/null | head -n 1)"
docker buildx inspect >/dev/null 2>&1 \
  || die "buildx 不可用：确认 workflow 里有 setup-buildx-action"

# ---------- 4. 基座：本仓库的 Alpine 基础镜像 ----------
if [ "${version}" = "latest" ]; then
  BASE_REF="${BASE_REPO}:latest"
else
  BASE_REF="${BASE_REPO}:${version}"
fi
info "基座引用 ${BASE_REF}"

attempt=0
while [ "${attempt}" -lt "${BASE_WAIT_ATTEMPTS}" ]; do
  if docker buildx imagetools inspect "${BASE_REF}" >/dev/null 2>&1; then
    break
  fi
  attempt=$((attempt + 1))
  info "等待基座 ${BASE_REF}（${attempt}/${BASE_WAIT_ATTEMPTS}）"
  sleep "${BASE_WAIT_SECONDS}"
done
docker buildx imagetools inspect "${BASE_REF}" >/dev/null 2>&1 \
  || die "找不到基座 ${BASE_REF}：先运行 build-alpine workflow 并传入相同的 version（latest 由每日 00:05 UTC 任务产出），再重试"

info "解析基座 ${BASE_REF} 的实际 Alpine 版本"
ALPINE_REAL="$(docker run --rm --platform "${RUN_PLATFORM}" "${BASE_REF}" \
  cat /etc/alpine-release 2>/dev/null | sed 's/-r[0-9]*$//' | tr -d '[:space:]' || true)"
printf '%s' "${ALPINE_REAL}" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+$' \
  || die "无法从 ${BASE_REF} 解析 Alpine 版本（得到：${ALPINE_REAL:-空}），检查 GHCR 与网络"

MINOR="$(printf '%s' "${ALPINE_REAL}" | cut -d. -f1,2)"
STAMP="${ALPINE_REAL}"
BASE_VERSION_REF="${BASE_REPO}:${STAMP}"

docker buildx imagetools inspect "${BASE_VERSION_REF}" >/dev/null 2>&1 \
  || die "找不到基座版本标签 ${BASE_VERSION_REF}：等 build-alpine workflow 完成 ${STAMP} 的构建后重试"
BASE_DIGEST="$(docker buildx imagetools inspect "${BASE_VERSION_REF}" \
  --format '{{.Manifest.Digest}}' 2>/dev/null || true)"
[ -n "${BASE_DIGEST}" ] || die "无法读取 ${BASE_VERSION_REF} 的 digest"

info "ALPINE_REAL ${STAMP}"
info "MINOR       ${MINOR}"
info "基座        ${BASE_VERSION_REF}@${BASE_DIGEST}"

# ---------- 4.5 解析 APK 索引指纹（缓存击穿点） ----------
# 装包层的缓存键里会带这个值。索引不变 → 命中；任何包升级 → 重跑 apk add。
# 解析失败就把本次降级成 CACHE=off：宁可全量重建，也不读可能过期的缓存。
# 只在 build 阶段解析：两个架构各解析自己那份 APKINDEX，merge 阶段不构建，
# 写进元数据的值是 per-arch 标记（而不是某一个架构的指纹，免得误导）。
APK_INDEX_DIGEST="per-arch"
if [ "${STAGE}" = "build" ] && [ "${CACHE}" = "on" ]; then
  info "解析 APK 仓库索引指纹（缓存击穿点，${PLATFORM}）"
  APK_INDEX_DIGEST="$(resolve_apk_index_digest "${BASE_VERSION_REF}@${BASE_DIGEST}")"
  if [ -z "${APK_INDEX_DIGEST}" ]; then
    warn "APK 索引解析失败，本次关闭缓存（全量重建）"
    CACHE="off"
    APK_INDEX_DIGEST="unknown"
  else
    info "APK_INDEX_DIGEST ${APK_INDEX_DIGEST}"
  fi
fi

# 公共构建参数。
#   FIREFOX_BASE_IMAGE 用 digest 引用，避免构建期间基座 latest 被下一次构建挪走；
#   FIREFOX_BASE_NAME 只用于 OCI base.name / base.digest 标签；
#   ALPINE_VERSION 写进 OCI version 标签，值就是解析出的实际版本；
#   APK_INDEX_DIGEST 是装包层的缓存击穿点，索引变了才会重跑 apk add。
# shellcheck disable=SC2086 # EXPECTED_ARG 需要按空格拆成多个参数
COMMON_ARGS="--pull --provenance=false --sbom=false ${EXPECTED_ARG} \
  --build-arg ALPINE_VERSION=${STAMP} \
  --build-arg FIREFOX_BASE_IMAGE=${BASE_VERSION_REF}@${BASE_DIGEST} \
  --build-arg FIREFOX_BASE_NAME=${BASE_VERSION_REF} \
  --build-arg FIREFOX_BASE_DIGEST=${BASE_DIGEST} \
  --build-arg APK_INDEX_DIGEST=${APK_INDEX_DIGEST} \
  --build-arg IMAGE_SOURCE=${IMAGE_SOURCE} \
  --build-arg BUILD_DATE=${BUILD_DATE} \
  --build-arg BUILD_REVISION=${BUILD_REVISION}"

# ---------- 5. 单架构构建（STAGE=build） ----------
# 每个架构在自己的 job 里构建一次，只推 <版本>-linux-<arch>；amd64 / arm64 是原生
# Runner，386 / ppc64le 由 workflow 注册 QEMU 后模拟（上游只有这两个额外架构有 firefox 包）。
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
    # shellcheck disable=SC2086 # COMMON_ARGS 需要按空格拆开
    set -- -t "${IMAGE}:${STAMP}-linux-${ARCH}" --platform "${PLATFORM}" ${COMMON_ARGS}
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
  [ -n "${ARCH_DIGEST}" ] || die "无法读取 ${IMAGE}:${STAMP}-linux-${ARCH} 的 manifest digest"
  info "${PLATFORM} digest ${ARCH_DIGEST}"

  echo "=============================="
  echo "✅ 单架构构建完成 ${IMAGE}:${STAMP}-linux-${ARCH}"
  echo "=============================="
  exit 0
fi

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

# ---------- 6. 合并多架构清单（STAGE=merge） ----------
# 取每个架构镜像清单的 digest（不是 <版本>-linux-<arch> 标签本身的 index digest），
# 4 个普通镜像清单合成出来的才是标准的多架构 index。
MERGE_SOURCES=""
SET_SEP=""
for arch in ${ALL_ARCHES}; do
  digest="$(manifest_digest_for "${IMAGE}:${STAMP}-linux-${arch}" "${arch}")"
  [ -n "${digest}" ] \
    || die "找不到 ${IMAGE}:${STAMP}-linux-${arch}（$(platform_for "${arch}") 构建可能未完成）"
  info "  ${arch} ${digest}"
  MERGE_SOURCES="${MERGE_SOURCES}${SET_SEP}${IMAGE}@${digest}"
  SET_SEP=" "
done

info "合并 ${IMAGE}:${STAMP}"
# shellcheck disable=SC2086 # 这里就是要按空格拆成多个源引用
set -- ${MERGE_SOURCES}
create_tag_with_retry "${IMAGE}:${STAMP}" "$@" \
  || die "合并 ${IMAGE}:${STAMP} 失败（已重试 3 次）"

# ---------- 7. 校验单平台标签 ----------
# 单平台标签由各 build job 各自推送，这里只核对它们指向的 digest 与合并后 index
# 的条目一致。不再重打一遍：多一次 registry 写入没有收益，还会把普通镜像清单换成
# 1 条目的 index（单平台标签的形状就变了）。
for arch in ${ALL_ARCHES}; do
  want="$(manifest_digest_for "${IMAGE}:${STAMP}" "${arch}")"
  got="$(manifest_digest_for "${IMAGE}:${STAMP}-linux-${arch}" "${arch}")"
  [ -n "${want}" ] || die "未在 ${IMAGE}:${STAMP} 中找到 $(platform_for "${arch}") 条目"
  [ "${want}" = "${got}" ] \
    || die "${IMAGE}:${STAMP}-linux-${arch} 指向 ${got:-空}，与 index 条目 ${want} 不一致"
done
info "单平台标签与合并后 index 的条目一致"

# ---------- 8. 冒烟测试（amd64，只跑一次） ----------
docker pull --platform linux/amd64 "${IMAGE}:${STAMP}" >/dev/null 2>&1 \
  || die "拉取 ${IMAGE}:${STAMP} 失败，latest 未提升"
info "冒烟测试 ${IMAGE}:${STAMP}（linux/amd64）"
FIREFOX_VERSION="$(docker run --rm --platform linux/amd64 "${IMAGE}:${STAMP}" \
  firefox --version 2>/dev/null | awk '{print $3}' || true)"
case "${FIREFOX_VERSION:-}" in
  [0-9]*.[0-9]*) : ;;
  *) die "冒烟失败：firefox --version 输出异常（得到：${FIREFOX_VERSION:-空}）" ;;
esac
# Firefox 没有 --dump-dom：用一个本地页面做真实截图，验证渲染进程能起来。
# 每次用独立 profile，避免复用上一次留在 /tmp 的锁或配置。
docker run --rm --platform linux/amd64 --shm-size=1g "${IMAGE}:${STAMP}" \
  sh -c 'mkdir -p /tmp/ff-profile \
    && printf "<h1>ok</h1>" >/tmp/ff-smoke.html \
    && firefox --headless --no-remote --profile /tmp/ff-profile --window-size=1280,720 \
      --screenshot /tmp/ff-smoke.png file:///tmp/ff-smoke.html \
    && test -s /tmp/ff-smoke.png' \
  >/dev/null 2>&1 \
  || die "冒烟失败：无头截图退出码非 0 或未生成图片"
[ "$(docker run --rm --platform linux/amd64 "${IMAGE}:${STAMP}" date +%Z 2>/dev/null)" = "CST" ] \
  || die "冒烟失败：容器内时区不是 CST"

label_base="$(docker image inspect \
  --format '{{index .Config.Labels "org.opencontainers.image.base.name"}}' \
  "${IMAGE}:${STAMP}" 2>/dev/null || true)"
[ "${label_base}" = "${BASE_VERSION_REF}" ] \
  || die "OCI label 校验失败：base.name=${label_base:-<空>}，期望 ${BASE_VERSION_REF}"
label_version="$(docker image inspect \
  --format '{{index .Config.Labels "org.opencontainers.image.version"}}' \
  "${IMAGE}:${STAMP}" 2>/dev/null || true)"
[ "${label_version}" = "${STAMP}" ] \
  || die "OCI label 校验失败：version=${label_version:-<空>}，期望 ${STAMP}"
info "firefox ${FIREFOX_VERSION}，渲染、时区与基座标签校验通过"

# ---------- 9. 提升可变标签（冒烟通过、且基座已对齐） ----------
# 与 golang/fnpack 相同的门闸：只有 <repo>:<tag> 已经指向本次基座 digest，
# 才把 firefox 的同名标签提升过去。手动构建旧分支（如 3.24）时，latest 仍在
# 3.25 上，这里会自动跳过，不会把 firefox:latest 拉回旧版本。
for tag in "${MINOR}" latest; do
  # inspect 读失败（制品库瞬时断流）不能当成「基座未对齐」静默跳过：
  # 重试 3 次仍读不到时打明确告警，并保持原有跳过语义（标签可能本来就不存在）。
  base_tag_digest=""
  inspect_n=1
  while [ "${inspect_n}" -le 3 ]; do
    if base_tag_digest="$(docker buildx imagetools inspect "${BASE_REPO}:${tag}" \
      --format '{{.Manifest.Digest}}' 2>/dev/null)"; then
      break
    fi
    if [ "${inspect_n}" -eq 3 ]; then
      warn "读取 ${BASE_REPO}:${tag} 失败（已重试 3 次）：无法确认基座是否对齐，跳过 ${IMAGE}:${tag} 提升"
      break
    fi
    warn "读取 ${BASE_REPO}:${tag} 第 ${inspect_n} 次失败，$((inspect_n * 5)) 秒后重试"
    sleep $((inspect_n * 5))
    inspect_n=$((inspect_n + 1))
  done
  if [ "${base_tag_digest}" != "${BASE_DIGEST}" ]; then
    info "跳过 ${IMAGE}:${tag}：${BASE_REPO}:${tag} 尚未指向 ${STAMP}"
    continue
  fi
  create_tag_with_retry "${IMAGE}:${tag}" "${IMAGE}:${STAMP}" \
    || die "提升 ${tag} 失败（已重试 3 次）"
  info "提升 ${IMAGE}:${tag} → ${STAMP}"
done

# ---------- 9.5 可选：同步到 Docker Hub（凭据齐全才推） ----------
# GHCR 仍是主仓库，注册成功与否不影响 GHCR 发布；只有两个 secret 都配置了才推。
# 复用 imagetools create 逐标签复制 GHCR 上已存在的同名标签：不重新构建、不下载层，
# 目标与源的多架构 digest 一致。源标签不存在时跳过，保持 Docker Hub 与 GHCR 同构
# （minor/latest 受基座对齐门禁约束，不能凭空造标签）。失败必须 die。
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
  # 多架构 + minor + latest + 每个单平台标签全部对齐，Docker Hub 与 GHCR 同构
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

# ---------- 10. 元数据 ----------
MANIFEST_REF="${IMAGE}:${STAMP}"
DIGEST="$(docker buildx imagetools inspect "${MANIFEST_REF}" \
  --format '{{.Manifest.Digest}}' 2>/dev/null || true)"
[ -n "${DIGEST}" ] || DIGEST="unknown"
DIGEST_SHORT="$(printf '%s' "${DIGEST#sha256:}" | cut -c1-12)"
# 每个平台各记一份体积：firefox_image_size / _arm64 是既有 key（徽章在用），
# 其余平台汇总进 firefox_image_sizes。
FIREFOX_SIZES=""
SIZE_AMD64="unknown"
SIZE_ARM64="unknown"
SET_SEP=""
for arch in ${ALL_ARCHES}; do
  mb="$(image_size_mb "${MANIFEST_REF}" "${arch}")"
  FIREFOX_SIZES="${FIREFOX_SIZES}${SET_SEP}${arch}=${mb}"
  SET_SEP=" "
  case "${arch}" in
    amd64) SIZE_AMD64="${mb}" ;;
    arm64) SIZE_ARM64="${mb}" ;;
  esac
done
BUILT_AT="$(date -u +%Y-%m-%dT%H:%M:%SZ)"

mkdir -p "$(dirname "${ANNOTATION_FILE}")"
cat >"${ANNOTATION_FILE}" <<EOF
{
  "firefox_image_ref": "${IMAGE}",
  "firefox_image_version": "${STAMP}",
  "firefox_image_digest": "${DIGEST}",
  "firefox_image_digest_short": "${DIGEST_SHORT}",
  "firefox_image_size": "${SIZE_AMD64}",
  "firefox_image_size_arm64": "${SIZE_ARM64}",
  "firefox_image_sizes": "${FIREFOX_SIZES}",
  "firefox_base_image": "${BASE_VERSION_REF}",
  "firefox_base_digest": "${BASE_DIGEST}",
  "firefox_apk_index_digest": "${APK_INDEX_DIGEST}",
  "firefox_cache": "${CACHE}",
  "firefox_version": "${FIREFOX_VERSION}",
  "firefox_built_at": "${BUILT_AT}",
  "revision": "${BUILD_REVISION}",
  "dockerhub_image": "${DOCKERHUB_IMAGE}",
  "dockerhub_pushed": "${DOCKERHUB_PUSHED}"
}
EOF

if [ -n "${GITHUB_OUTPUT:-}" ]; then
  {
    printf 'firefox_image_version=%s\n' "${STAMP}"
    printf 'firefox_version=%s\n' "${FIREFOX_VERSION}"
    printf 'firefox_image_digest=%s\n' "${DIGEST}"
  } >>"${GITHUB_OUTPUT}"
fi

info "digest    ${DIGEST}"
info "size      ${FIREFOX_SIZES}"
info "firefox  ${FIREFOX_VERSION}"
info "元数据    ${ANNOTATION_FILE}"

echo "=============================="
echo "🎉 Firefox 镜像构建完成 ${IMAGE}:${STAMP}"
echo "=============================="
