#!/bin/bash -eux
# `extra` stage, inside the SDK image: see create-extra.sh.
source ./common.sh
source ../common/build-onnxruntime.sh
EXTRA_PLATFORM=linux build_onnxruntime
