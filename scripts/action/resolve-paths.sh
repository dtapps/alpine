#!/bin/sh
# Resolve paths：校验 working-directory / bin-dir 的相对路径，算 artifact 名称与路径。
# 传入：WORKING_DIRECTORY / ARTIFACT_NAME / BIN_DIR（composite action 的 env）。
# 输出：workdir / artifact_name / artifact_path → GITHUB_OUTPUT。
set -eu

wd="${WORKING_DIRECTORY:-.}"
wd="${wd%/}"
while [ "${wd#./}" != "${wd}" ]; do
  wd="${wd#./}"
done
case "${wd}" in
  /* | [[:alpha:]]:*)
    echo "::error::working-directory 必须是相对仓库根的路径（如 . 或 app），收到：${WORKING_DIRECTORY:-}" >&2
    exit 1
    ;;
esac
if [ -z "${wd}" ]; then
  wd='.'
fi

name="${ARTIFACT_NAME:-alpine}"

bin_dir="${BIN_DIR:-}"
case "${bin_dir}" in
  '')
    path=''
    ;;
  /* | [[:alpha:]]:*)
    echo "::error::bin-dir 必须是相对 working-directory 的路径，收到：${bin_dir}" >&2
    exit 1
    ;;
  *)
    if [ "${wd}" = '.' ]; then
      path="${bin_dir}"
    else
      path="${wd}/${bin_dir}"
    fi
    ;;
esac

{
  printf 'workdir=%s\n' "${wd}"
  printf 'artifact_name=%s\n' "${name}"
  printf 'artifact_path=%s\n' "${path}"
} >>"${GITHUB_OUTPUT}"

echo "workdir:  ${wd}"
echo "artifact: ${name} ← ${path:-<不上传>}"
