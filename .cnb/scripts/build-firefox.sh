#!/bin/sh
# ===================================================================
# 两阶段构建并推送 Firefox 镜像（CNB）
#
#   STAGE=build → 在原生 Runner（cnb:arch:amd64 / cnb:arch:arm64:v8）上构建
#                 单架构镜像并推 <alpine 版本>-linux-<arch>
#   STAGE=merge → 把两份单架构清单合成多架构 <alpine 版本>，冒烟通过、且基座
#                 对齐时提升 <major.minor> / latest，并写元数据
#
# 产物路径：<registry>/<仓库 slug>/firefox
#
# 标签与 Alpine 基础镜像同一套契约 —— 标签里的版本号来自基座，不是入参：
#   <alpine 版本>               本次基座的实际版本（如 3.25.1），merge 阶段合成后推送
#   <major.minor>               滚动 minor（如 3.25），冒烟通过且基座对齐后提升
#   latest                      最近一次成功构建，规则同上
#   <alpine 版本>-linux-amd64   该架构 build pipeline 原生构建后直接推送
#   <alpine 版本>-linux-arm64   同上
#
# 设计约束（改之前先读，六条互相牵制）：
#   1. 镜像必须挂在 <仓库 slug>/firefox 这个子路径下：本仓库同时发布 Alpine
#      基础镜像（<仓库 slug>），firefox 若推到 <仓库 slug> 会把它的 latest 顶掉。
#   2. 基座必须是本仓库构建的 Alpine 基础镜像：按 version 选 <slug>:latest /
#      :3.25 / :3.25.1，进容器读 /etc/alpine-release 得到实际版本，再钉住
#      <slug>:<实际版本> 的 digest。找不到就失败，不会退回官方 alpine。
#   3. 标签用解析出来的实际 Alpine 版本。latest / minor 只在基座对应标签已指向
#      同一 digest 时提升，Firefox 永远不会跑到基座前面。
#   4. 必须 source 执行：##[set-output] 与 export 只在当前 shell 生效。
#   5. registry 缓存按「上游是否真的变了」失效：装包层的缓存键里带 APK 索引
#      指纹（apk update 后对 APKINDEX 求 sha256）。索引不变就命中；任何包升级
#      就重跑 apk add。每日 cron 仍然检查上游，但没变化时不再白装数百 MB。
#      CACHE=off 可退回全量重建。
#   6. 变体不再发布：需要中文字体或 geckodriver 的下游，用 --build-arg
#      WITH_CJK=1 / WITH_GECKODRIVER=1 自行派生，本流水线只发一个中性镜像。
#
# 依赖：docker buildx（CNB services: docker 自带）、jq 可选、git 可选。
# ===================================================================
set -eu

# ---------- 常量 ----------
# 路径写死、不做变量拼接：与 build-alpine.sh 一样，这一行没有 ${...}，
# 谁来做模板处理都改不到它。
DOCKERFILE=".cnb/docker/Dockerfile.firefox"
STAGE="${STAGE:-}"
ARCH="${ARCH:-}"
MIN_IMAGE_BYTES=1048576
EPOCH_DATE="1970-01-01T00:00:00Z"
# 基座由另一条流水线产出：手动触发时最多等 5 分钟（20 × 15s）
BASE_WAIT_ATTEMPTS=20
BASE_WAIT_SECONDS=15
# registry 缓存：每个镜像用自己的 <镜像>:buildcache-<arch>，不和其他镜像/架构共用
CACHE_REF_SUFFIX="buildcache"
CACHE_MODE="min"
# 构建公告跟踪的关键包：浏览器本体 + 显式安装项 + 安全敏感的传递依赖。
# 不记录全部 180+ 个包，避免评论被图形栈依赖的噪声淹没。
KEY_PACKAGES="firefox ca-certificates font-freefont fontconfig tzdata tini openssl libssl3 libcrypto3 nss nspr gtk+3.0 freetype harfbuzz libstdc++ zlib glib"

# ---------- 输出助手 ----------
info() { printf '  %s\n' "$*"; }
warn() { printf '警告: %s\n' "$*" >&2; }
_selfcheck=ok
die() {
  printf '错误: %s\n' "$*" >&2
  exit 1
}

# ---------- 自检：脚本必须原样到达 runner ----------
# 与 build-alpine.sh 相同的探针：脚本被 imports 改写时，${...} 会变成带引号的
# 字面量，这里立刻停下并指路，而不是等某个下游命令报怪错。
case "${_selfcheck:-missing}" in
  ok) : ;;
  *) die '脚本被外部改写：${...} 没有正常展开（检查 .cnb.yml 的 imports 是否又引入了本脚本）' ;;
esac

# ---------- 阶段与目标架构 ----------
# 同一个事件并行起三条 pipeline：build amd64 / build arm64 原生各构建一个架构，
# merge 用 cnb:await 等两个 key 就绪后再合并，所以这里必须按 STAGE 分流。
case "${STAGE}" in
  build | merge) : ;;
  *) die "STAGE 只接受 build / merge，收到：${STAGE:-空}" ;;
esac
if [ "${STAGE}" = "build" ]; then
  case "${ARCH}" in
    amd64 | arm64) : ;;
    *) die "STAGE=build 需要 ARCH=amd64 或 arm64，收到：${ARCH:-空}" ;;
  esac
  PLATFORM="linux/${ARCH}"
else
  [ -z "${ARCH}" ] || die "STAGE=merge 不接受 ARCH（收到：${ARCH}）"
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

# ---------- manifest / 体积助手 ----------
# 取某平台「镜像清单」的 digest。必须定位到镜像清单本身：manifest list / index
# 没有 layers 字段，对它求体积只会得到几 KB 的假值。
manifest_digest_for() ( # $1=镜像引用 $2=arch
  ref=$1
  arch=$2
  # 单架构产物可能是普通镜像清单（--provenance=false）：它没有平台列表，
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

# 单平台压缩体积（字节）。只对「镜像清单」求和：layers 之和 + config。
# 解析失败输出 -1（不输出假的小数字）。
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
# 解析失败输出空串，调用方据此关闭缓存（宁可全量重建，也不读可能过期的缓存）。
resolve_apk_index_digest() ( # $1=基础镜像引用
  ref=$1
  docker run --rm --platform "${PLATFORM}" "${ref}" sh -eu -c '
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

# 镜像路径：Alpine 基础镜像占据 <slug>，firefox 挂在子路径下
IMAGE="${CNB_DOCKER_REGISTRY}/${CNB_REPO_SLUG_LOWERCASE}/firefox"
BASE_REPO="${CNB_DOCKER_REGISTRY}/${CNB_REPO_SLUG_LOWERCASE}"
case "${IMAGE}" in
  */firefox) : ;;
  *) die "镜像路径异常：${IMAGE}（必须以 /firefox 结尾，否则会顶掉 Alpine 基础镜像的标签）" ;;
esac

# cron 不传 version。用 set +u 临时关掉未定义检查来兜住，而不是写成 ${version:-}：
# 带 :- 的写法在 CI 的模板处理里被改写风险最高（见 .cnb.yml 的 imports 注释）。
set +u
version="$version"
expected_firefox_major="$expected_firefox_major"
set -u

version=$(printf '%s' "${version}" | tr -d '[:space:]')
version=$(printf '%s' "${version}" | sed 's/[^[:print:]]//g')
[ -n "${version}" ] || version="latest"

echo "=============================="
echo "🔧 构建多架构 Firefox 镜像"
echo "=============================="
info "IMAGE     ${IMAGE}"
info "version   ${version}（Alpine 版本；latest = 跟随基座 latest）"

# ---------- 1. version 校验 ----------
# 只接受 latest 或 3.24 / 3.24.3 这类 Alpine 版本号；Firefox 版本号一律拒绝。
# 这里不接受 digest：本仓库的基座标签是 <slug>:<实际版本>，上游 alpine 的 digest
# 与本仓库产物的 digest 不是同一个值。
if [ "${version}" != "latest" ]; then
  printf '%s' "${version}" | grep -Eq '^[0-9]+\.[0-9]+(\.[0-9]+)?$' \
    || die "version 只接受 latest / 3.24 / 3.24.3，收到：${version}（这里填的是 Alpine 版本，不是 Firefox 版本）"
fi

# ---------- 1.5 可选的 Firefox 主版本断言覆盖 ----------
# 按钮输入 expected_firefox_major：留空 = 用 Dockerfile 里的 EXPECTED_FIREFOX_MAJOR；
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
printf '%s' "${CNB_TOKEN}" \
  | docker login -u "${CNB_TOKEN_USER_NAME}" --password-stdin "${CNB_DOCKER_REGISTRY}" >/dev/null \
  || die "docker login 失败"

# 与 build-alpine.sh 一致：BUILD_DATE 取最后一次提交时间，同一份源码重复构建
# 得到同样的 config/label，便于逐字节比对
BUILD_DATE="$(git log -1 --format=%cI 2>/dev/null || true)"
[ -n "${BUILD_DATE}" ] || BUILD_DATE="${EPOCH_DATE}"
BUILD_REVISION="${CNB_COMMIT:-unknown}"
if [ "${BUILD_REVISION}" = "unknown" ]; then
  info "⚠️ CNB_COMMIT 为空，OCI revision 记为 unknown"
fi

# ---------- 3. buildx 自检 ----------
# CNB 的 services: docker 默认已内置 buildx，单架构构建直接用（不需要 QEMU）；
# 不要再 docker buildx create --driver docker-container（受限容器拉不起嵌套 buildkitd）。
info "buildx $(docker buildx version 2>/dev/null | head -n 1)"
docker buildx inspect >/dev/null 2>&1 \
  || die "buildx 不可用：确认流水线里声明了 services: docker"

# attestation 开关：buildx 0.10 以下不认 --provenance/--sbom，缺了是硬失败，
# 所以先探测再决定。关掉之后 manifest list 里每个架构只剩一个条目。
ATTEST_ARGS=""
if docker buildx build --help 2>&1 | grep -q -- '--provenance'; then
  ATTEST_ARGS="--provenance=false --sbom=false"
else
  info "⚠️ 当前 buildx 不支持 --provenance，跳过关闭 attestation（体积解析可能取到 index）"
fi

# ---------- 4. 基座：本仓库的 Alpine 基础镜像 ----------
# version 只决定「选哪个基座标签」：
#   latest → <仓库 slug>:latest
#   3.24   → <仓库 slug>:3.24（build-alpine 冒烟通过后提升的 minor 标签）
#   3.24.3 → <仓库 slug>:3.24.3（需先以该版本构建过基座）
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
  || die "找不到基座 ${BASE_REF}：先运行 build-alpine 流水线并传入相同的 version（latest 由每日 00:05 任务产出），再重试"

# 实际版本从基座容器里读，而不是相信标签名：latest / 3.24 都可能指向 3.24.x。
info "解析基座 ${BASE_REF} 的实际 Alpine 版本"
ALPINE_REAL="$(docker run --rm --platform "${PLATFORM}" "${BASE_REF}" \
  cat /etc/alpine-release 2>/dev/null | sed 's/-r[0-9]*$//' | tr -d '[:space:]' || true)"
printf '%s' "${ALPINE_REAL}" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+$' \
  || die "无法从 ${BASE_REF} 解析 Alpine 版本（得到：${ALPINE_REAL:-空}），检查制品库与网络"

MINOR="$(printf '%s' "${ALPINE_REAL}" | cut -d. -f1,2)"
STAMP="${ALPINE_REAL}"
BASE_VERSION_REF="${BASE_REPO}:${STAMP}"

# build-alpine 先推 <版本>、冒烟通过后才提升 latest/minor，所以 latest 能解析到
# 某个版本时，该版本标签必然已存在。手动指定 3.24 时同理。
docker buildx imagetools inspect "${BASE_VERSION_REF}" >/dev/null 2>&1 \
  || die "找不到基座版本标签 ${BASE_VERSION_REF}：等 build-alpine 完成 ${STAMP} 的构建后重试"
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
  info "解析 APK 仓库索引指纹（缓存击穿点，linux/${ARCH}）"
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
# shellcheck disable=SC2086 # ATTEST_ARGS / EXPECTED_ARG 需要按空格拆成多个参数
COMMON_ARGS="--pull ${ATTEST_ARGS} ${EXPECTED_ARG} \
  --build-arg ALPINE_VERSION=${STAMP} \
  --build-arg FIREFOX_BASE_IMAGE=${BASE_VERSION_REF}@${BASE_DIGEST} \
  --build-arg FIREFOX_BASE_NAME=${BASE_VERSION_REF} \
  --build-arg FIREFOX_BASE_DIGEST=${BASE_DIGEST} \
  --build-arg APK_INDEX_DIGEST=${APK_INDEX_DIGEST} \
  --build-arg BUILD_DATE=${BUILD_DATE} \
  --build-arg BUILD_REVISION=${BUILD_REVISION} \
  --build-arg IMAGE_SOURCE=${CNB_REPO_URL_HTTPS}"

# ---------- 5. 原生单架构构建（STAGE=build） ----------
# 只构建一个中性镜像；-cjk / -headless 不再由 CI 发布。
# 每个架构只在自己的 Runner 上构建一次，只推 <版本>-linux-<arch>；
# 多架构 <版本> 由 merge 阶段合成，冒烟失败时 latest / minor 不会动。
# registry 缓存：按架构拆成 <镜像>:buildcache-<arch>，mode=min（单阶段构建）；
# 两条 pipeline 并行写同一个 ref 会互相覆盖。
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
    build_image off || die "docker buildx build 失败（CACHE=off）"
  elif ! build_image on; then
    # 有的 registry 不接受 buildx 缓存清单，而且缓存导出是在镜像推完之后才报错。
    # 去掉缓存重试一次，别让当天的构建白跑。
    warn "带缓存的构建失败：可能是 registry 不支持 buildx 缓存清单，去掉缓存重试一次"
    build_image plain || die "docker buildx build 失败"
  fi

  ARCH_DIGEST="$(docker buildx imagetools inspect "${IMAGE}:${STAMP}-linux-${ARCH}" \
    --format '{{.Manifest.Digest}}' 2>/dev/null || true)"
  [ -n "${ARCH_DIGEST}" ] || die "无法读取 ${IMAGE}:${STAMP}-linux-${ARCH} 的 manifest digest"
  info "linux/${ARCH} digest ${ARCH_DIGEST}"

  echo "=============================="
  echo "✅ 单架构构建完成 ${IMAGE}:${STAMP}-linux-${ARCH}"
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

# $1=arch → 输出多架构 index 里的一条 descriptor（带 platform）。
# 单架构产物可能是 index（带 attestation），也可能是普通清单，统一先用
# manifest_digest_for 定位到该架构的镜像清单，再取它的 mediaType 与字节数：
# 这样多架构 index 里只有两个镜像清单条目，不会嵌套 index。
manifest_entry() (
  arch=$1
  digest="$(manifest_digest_for "${IMAGE}:${STAMP}-linux-${arch}" "${arch}")"
  [ -n "${digest}" ] \
    || {
      warn "找不到 ${IMAGE}:${STAMP}-linux-${arch} 的 linux/${arch} 清单"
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

# ---------- 6. 合并多架构清单（STAGE=merge） ----------
# 两条 build pipeline 的产物已经在制品库里，这里只拼一份几 KB 的 index 再 PUT，
# 不复制任何层 blob。STAMP 在 merge 阶段重新解析一次：三条 pipeline 同时启动，
# 基座同一个 latest（或同一个 version 入参）解析出的版本一致；万一上游恰好在
# 两次解析之间换版，下面会因找不到对应的单架构标签而明确失败，不会合出坏清单。
ENTRY_AMD64="$(manifest_entry amd64)" \
  || die "读取 ${IMAGE}:${STAMP}-linux-amd64 清单失败（amd64 构建可能未完成）"
ENTRY_ARM64="$(manifest_entry arm64)" \
  || die "读取 ${IMAGE}:${STAMP}-linux-arm64 清单失败（arm64 构建可能未完成）"
info "合并 ${IMAGE}:${STAMP}"
info "  amd64 ${ENTRY_AMD64}"
info "  arm64 ${ENTRY_ARM64}"

# 外层清单的 mediaType 跟子清单走：两个架构都是 Docker v2 镜像清单时写 manifest list，
# 其余写 OCI index —— 与 GitHub 侧 imagetools create 的判定一致，不产出
# 「OCI index 指向 Docker v2 子清单」这种混合形状。
case "${ENTRY_AMD64} ${ENTRY_ARM64}" in
  *"${DOCKER_MANIFEST_MEDIA}"*"${DOCKER_MANIFEST_MEDIA}"*)
    INDEX_MEDIA="application/vnd.docker.distribution.manifest.list.v2+json"
    ;;
esac

MERGE_TMP="$(mktemp -d)"
{
  printf '{"schemaVersion":2,"mediaType":"%s","manifests":[' "${INDEX_MEDIA}"
  printf '%s,' "${ENTRY_AMD64}"
  printf '%s' "${ENTRY_ARM64}"
  printf ']}\n'
} >"${MERGE_TMP}/index.json"

put_manifest_body "${STAMP}" "${MERGE_TMP}/index.json" "${INDEX_MEDIA}" >/dev/null \
  || die "合并 ${IMAGE}:${STAMP} 失败（Registry API PUT）"
# digest 统一从制品库读回来：PUT 响应里没有 Docker-Content-Digest 时不会拿到 unknown。
INDEX_DIGEST="$(docker buildx imagetools inspect "${IMAGE}:${STAMP}" \
  --format '{{.Manifest.Digest}}' 2>/dev/null || true)"
[ -n "${INDEX_DIGEST}" ] || die "合并 ${IMAGE}:${STAMP} 后读不到 digest"
for arch in amd64 arm64; do
  [ -n "$(manifest_digest_for "${IMAGE}:${STAMP}" "${arch}")" ] \
    || die "合并后的 ${IMAGE}:${STAMP} 缺少 linux/${arch} 条目"
done
info "合并完成 ${IMAGE}:${STAMP} ← ${INDEX_DIGEST}"

# ---------- 7. 冒烟测试（amd64，只跑一次） ----------
# 放在提升 latest / minor 之前：镜像坏了就不动移动标签。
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

# 反向确认「确实基于本仓库的 alpine」：OCI 标签必须指向本次解析的基座。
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

# ---------- 8. 提升可变标签（冒烟通过、且基座已对齐） ----------
# 与 golang/fnpack 相同的门闸：只有 <仓库 slug>:<tag> 已经指向本次基座 digest，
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
  put_manifest "${tag}" "${STAMP}" \
    || die "提升 ${tag} 失败（Registry API PUT）"
  info "提升 ${IMAGE}:${tag} → ${STAMP}"
done

# ---------- 9. 元数据 ----------
MANIFEST_REF="${IMAGE}:${STAMP}"
DIGEST="$(docker buildx imagetools inspect "${MANIFEST_REF}" \
  --format '{{.Manifest.Digest}}' 2>/dev/null || true)"
[ -n "${DIGEST}" ] || DIGEST="unknown"
DIGEST_SHORT="$(printf '%s' "${DIGEST#sha256:}" | cut -c1-12)"
SIZE_AMD64="$(image_size_mb "${MANIFEST_REF}" amd64)"
SIZE_ARM64="$(image_size_mb "${MANIFEST_REF}" arm64)"
BUILT_AT="$(date -u +%Y-%m-%dT%H:%M:%SZ)"

# 关键软件包版本：写进元数据，构建公告用它做版本 diff。
# 直接读 apk 数据库（/lib/apk/db/installed），P:/V: 两行就是包名与版本。
FIREFOX_APK_VERSIONS="$(docker run --rm --platform linux/amd64 "${IMAGE}:${STAMP}" \
  awk -F: '
    /^P:/ { p = substr($0, 3); v = ""; next }
    /^V:/ { v = substr($0, 3); if (p != "" && v != "") print p "=" v; p = "" }
  ' /lib/apk/db/installed 2>/dev/null \
  | awk -v want="${KEY_PACKAGES}" '
      BEGIN { n = split(want, a, " "); for (i = 1; i <= n; i++) keep[a[i]] = 1 }
      { split($0, kv, "="); if (kv[1] in keep) print }
    ' \
  | sort | tr '\n' ' ' | sed 's/[[:space:]]*$//' || true)"
[ -n "${FIREFOX_APK_VERSIONS}" ] || FIREFOX_APK_VERSIONS="unknown"

# 提示：本仓库同时发布 Alpine 基础镜像，它的元数据用 image_* 无前缀键，
# 这里必须全部加 firefox_ 前缀，否则同一个 commit 上两组键互相覆盖。
# 文件名也分开（annotation-firefox.json vs annotation.json）：CNB 的两个 job
# 跑在同一份工作区里时，先跑的那个写的文件会被后跑的覆盖。
mkdir -p .cnb
cat >.cnb/annotation-firefox.json <<EOF
{
  "firefox_image_ref": "${IMAGE}",
  "firefox_image_version": "${STAMP}",
  "firefox_image_digest": "${DIGEST}",
  "firefox_image_digest_short": "${DIGEST_SHORT}",
  "firefox_image_size": "${SIZE_AMD64}",
  "firefox_image_size_arm64": "${SIZE_ARM64}",
  "firefox_base_image": "${BASE_VERSION_REF}",
  "firefox_base_digest": "${BASE_DIGEST}",
  "firefox_apk_index_digest": "${APK_INDEX_DIGEST}",
  "firefox_apk_versions": "${FIREFOX_APK_VERSIONS}",
  "firefox_cache": "${CACHE}",
  "firefox_version": "${FIREFOX_VERSION}",
  "firefox_built_at": "${BUILT_AT}",
  "revision": "${BUILD_REVISION}"
}
EOF

printf '##[set-output firefox_image_version=%s]\n' "${STAMP}"
printf '##[set-output firefox_version=%s]\n' "${FIREFOX_VERSION}"
printf '##[set-output firefox_image_digest=%s]\n' "${DIGEST}"
info "digest    ${DIGEST}"
info "size      amd64 ${SIZE_AMD64} / arm64 ${SIZE_ARM64}"
info "firefox  ${FIREFOX_VERSION}"
case "${FIREFOX_APK_VERSIONS}" in
  unknown) info "软件包    读取失败（记为 unknown）" ;;
  *) info "软件包    $(printf '%s' "${FIREFOX_APK_VERSIONS}" | tr ' ' '\n' | awk 'NF { n++ } END { print n + 0 }') 个（关键包）" ;;
esac
info "元数据    .cnb/annotation-firefox.json"

echo "=============================="
echo "🎉 Firefox 镜像构建完成 ${IMAGE}:${STAMP}"
echo "=============================="
