#!/usr/bin/env bash
#
# 构建 apollo-configservice 镜像，默认推送到 REGISTRY，PUSH=false 时只加载到本地 docker（如 OrbStack）
# 用法: ./build-configservice.sh                  # VERSION=2.1.0, TAG=2.1.0-debian12，构建并推送
#       VERSION=2.5.2 ./build-configservice.sh    # TAG=2.5.2-debian12
#       PUSH=false ./build-configservice.sh       # 只构建并加载到本地 docker，不推送（仅支持单平台）
#
set -euo pipefail

COMPONENT="configservice"

REGISTRY="${REGISTRY:-zetta-docker-repository-registry.cn-beijing.cr.aliyuncs.com/zetta-studio}"
IMAGE_NAME="${IMAGE_NAME:-apollo-${COMPONENT}}"
# VERSION 为 maven 构建版本（通过 -Drevision 传入），TAG 在其后追加基础系统后缀
VERSION="${VERSION:-2.1.0}"
TAG="${TAG:-${VERSION}-debian12}"

# docker file名称，名称可指定，默认为“Dockerfile”
DOCKERFILE="${DOCKERFILE:-Dockerfile}"
# ---- 指定平台架构，支持 "linux/amd64"、 "linux/arm64"、"linux/amd64,linux/arm64"(混合架构) 三种，当前默认为 amd64
platforms="${PLATFORMS:-linux/amd64}"

# true: 构建后推送到 REGISTRY；false: 构建后加载到本地 docker，不推送
PUSH="${PUSH:-true}"

# 额外的 maven 参数，例如 MVN_ARGS="-Dapollo_profile=github"
MVN_ARGS="${MVN_ARGS:-}"

docker_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"   # .../apollo-configservice/src/main/docker
module_dir="$(cd "${docker_dir}/../../.." && pwd)"           # .../apollo-configservice
project_root="$(dirname "$module_dir")"                      # .../apollo
module="apollo-${COMPONENT}"

# 本地加载（--load）不支持多平台镜像，提前失败，避免打完包才报错
if [ "${PUSH}" != "true" ] && [[ "${platforms}" == *,* ]]; then
  echo "PUSH=${PUSH} 时只支持单平台，当前 PLATFORMS=${platforms}"
  exit 1
fi

# 1. maven 打包（在根目录执行，-am 同时构建依赖模块）
echo "==> mvn clean package -DskipTests -pl ${module} -am -Drevision=${VERSION}"
(cd "${project_root}" && mvn clean package -DskipTests -pl "${module}" -am -Drevision="${VERSION}" ${MVN_ARGS})

# 2. 把 Dockerfile 和产物放进临时构建上下文，不污染源码目录，也不会带入旧版本的 zip
zip_name="${module}-${VERSION}-github.zip"
zip_file="${module_dir}/target/${zip_name}"
if [ ! -f "${zip_file}" ]; then
  echo "${zip_file} does not exist"
  exit 1
fi

context_dir="$(mktemp -d)"
cleanup() {
  rm -f "${context_dir}"/*
  rmdir "${context_dir}"
}
trap cleanup EXIT

cp "${docker_dir}/${DOCKERFILE}" "${context_dir}/${DOCKERFILE}"
cp "${zip_file}" "${context_dir}/"
echo "==> prepared build context ${context_dir} (${zip_name})"

# 3. 构建镜像并推送或加载到本地
image="${REGISTRY}/${IMAGE_NAME}:${TAG}"
if [ "${PUSH}" = "true" ]; then
  output_flag="--push"
else
  output_flag="--load"
fi
echo "==> building ${image} (platforms: ${platforms}, output: ${output_flag})"
docker buildx build \
    --platform "${platforms}" \
    --file "${context_dir}/${DOCKERFILE}" \
    --build-arg "VERSION=${VERSION}" \
    --tag "${image}" \
    "${output_flag}" \
    "${context_dir}"

if [ "${PUSH}" = "true" ]; then
  echo "==> pushed ${image}"
else
  echo "==> loaded ${image} into local docker"
fi
