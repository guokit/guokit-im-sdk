#!/usr/bin/env bash
# pub.dev 发布前判断，在包目录下运行：bash ../.github/scripts/pub-check.sh <包名>
# 往 $GITHUB_OUTPUT 写 mode：skip（版本已在 pub.dev 上）/ publish（tag 触发且版本与 tag 一致）/ dry-run（手动触发）。
# tag 触发、版本没发过却与 tag 不一致时报错退出：pub.dev 会按 tag 拒收，早点说清楚。
set -euo pipefail

name="$1"
version=$(sed -n 's/^version: *//p' pubspec.yaml)
out="${GITHUB_OUTPUT:-/dev/stdout}"

if [ "${GITHUB_REF_TYPE:-}" != tag ]; then
  echo "手动触发：$name $version 只做 dry-run"
  echo "mode=dry-run" >> "$out"
  exit 0
fi

tag_version="${GITHUB_REF_NAME#v}"
if curl -fsS -H 'Accept: application/vnd.pub.v2+json' "https://pub.dev/api/packages/$name" \
  | grep -q "\"version\":\"$version\""; then
  echo "$name $version 已在 pub.dev 上，跳过"
  if [ "$tag_version" != "$version" ]; then
    echo "::notice::tag ${GITHUB_REF_NAME} 与 $name 的 ${version} 不同，$name 没发新版；有改动的话先改版本号"
  fi
  echo "mode=skip" >> "$out"
  exit 0
fi

if [ "$tag_version" != "$version" ]; then
  echo "::error::$name 的 ${version} 还没发过，但与 tag ${GITHUB_REF_NAME} 不一致，pub.dev 会拒收；改 pubspec.yaml 版本或重打 tag"
  exit 1
fi

echo "发布 $name $version"
echo "mode=publish" >> "$out"
