#!/usr/bin/env bash
set -ex

scripts_path=$(dirname "$(readlink -f "$0")")
source "${scripts_path}/common.sh"

if [ ! -f "openssl-${OPENSSL_VERSION}.tar.gz" ]; then
  wget -q https://github.com/openssl/openssl/releases/download/openssl-${OPENSSL_VERSION}/openssl-${OPENSSL_VERSION}.tar.gz
fi
echo "$OPENSSL_SHA256  openssl-${OPENSSL_VERSION}.tar.gz" | sha256sum -c -
tar -xzf openssl-${OPENSSL_VERSION}.tar.gz
rm openssl-${OPENSSL_VERSION}.tar.gz
cd openssl-${OPENSSL_VERSION}/
# --libdir: 64-bit targets would install into lib64, where nothing looks. The other options leave out what libtorrent never uses:
# they make a program 0.7 MB smaller, and the first message of a TLS connection fits into one packet (no-ml-kem)
CROSS_COMPILE=${CROSS_TRIPLE}- run ./Configure threads no-shared no-module no-apps no-docs no-tests \
  no-legacy no-quic no-cms no-cmp no-ml-kem no-ml-dsa no-slh-dsa ${OPENSSL_OPTS} --prefix=${CROSS_ROOT} --libdir=lib
run make -j $(cat /proc/cpuinfo | grep processor | wc -l) 
run make install 
if [[ "${CROSS_TRIPLE}" == *-linux-gnu* ]] && grep -q -- -latomic "${CROSS_ROOT}/lib/pkgconfig/libcrypto.pc"; then
  # 32-bit ARM needs libatomic, which devices may not have: the static one is found first here. Go refuses -l:libatomic.a
  cp "$(${CROSS_TRIPLE}-gcc -print-file-name=libatomic.a)" "${CROSS_ROOT}/lib/"
fi
rm -rf `pwd`
