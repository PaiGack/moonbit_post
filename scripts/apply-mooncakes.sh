#!/usr/bin/env bash
# 使用 mooncakes 国内镜像源 
#
# 用法：
#   ./scripts/publish_to_mooncakes.sh

set -euo pipefail

cp ./mooncakes-ustc.json  ~/.moon/config.json
