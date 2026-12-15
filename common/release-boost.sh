#!/bin/bash -eu

export VERSION=93
export SDK_RELEASE=31
export SHA256=f398a9271c363c7a6bb51f57734db9226dd8a89be2bad6792ba906c9e5b0febb

NAME=boost_1_${VERSION}_0

curl -fL --retry 3 -O "https://archives.boost.io/release/1.${VERSION}.0/source/${NAME}.tar.bz2"
echo "${SHA256}  ${NAME}.tar.bz2" | sha256sum -c

rm -rf unix
mkdir unix
tar xjf "${NAME}.tar.bz2" -C unix "${NAME}/boost" "${NAME}/README.md" "${NAME}/LICENSE_1_0.txt"
tar -C unix -czf "${NAME}.tar.gz" "${NAME}"
rm -rf unix

echo "Upload with: gh release upload sdk${SDK_RELEASE} ${NAME}.tar.gz -R ossia/sdk"
