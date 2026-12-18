#!/bin/sh
# Export env：把 env 输入里的多行 KEY=VALUE 写入 GITHUB_ENV，供后续步骤（含 command）使用。
# 传入：EXTRA_ENV（composite action 的 env）。
set -eu

if [ -z "${EXTRA_ENV:-}" ]; then
  echo "env: <无额外环境变量>"
  exit 0
fi

# 先落临时文件再逐行读：避免 here-doc / 管道在值里遇到 $ 或反引号时被展开，
# 也让非法行能在脚本内直接 exit（管道会进子 shell，退出码不总是传得回来）。
tmp="$(mktemp)"
trap 'rm -f "${tmp}"' EXIT HUP INT TERM
printf '%s\n' "${EXTRA_ENV}" >"${tmp}"

count=0
while IFS= read -r line || [ -n "${line}" ]; do
  [ -z "${line}" ] && continue
  case "${line}" in
    *=*) ;;
    *)
      echo "::error::env 每行必须是 KEY=VALUE，收到：${line}" >&2
      exit 1
      ;;
  esac
  key="${line%%=*}"
  case "${key}" in
    '' | [0-9]* | *[!A-Za-z0-9_]*)
      echo "::error::env 变量名非法：${key}" >&2
      exit 1
      ;;
  esac
  printf '%s\n' "${line}" >>"${GITHUB_ENV}"
  count=$((count + 1))
done <"${tmp}"

echo "env: 已导出 ${count} 个变量（后续步骤可见）"
