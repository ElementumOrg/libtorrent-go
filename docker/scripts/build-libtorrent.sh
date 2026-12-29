#!/usr/bin/env bash
set -ex

scripts_path=$(dirname "$(readlink -f "$0")")
source "${scripts_path}/common.sh"

if [ -v LT_PTHREADS ]; then
  echo "#define BOOST_SP_USE_PTHREADS" >> ${CROSS_ROOT}/include/boost/config/user.hpp
fi
if [ ! -f "${LIBTORRENT_VERSION}.tar.gz" ]; then
  wget -q https://github.com/arvidn/libtorrent/archive/`echo ${LIBTORRENT_VERSION} | sed 's/\\./_/g'`.tar.gz
fi
tar -xzf ${LIBTORRENT_VERSION}.tar.gz
rm ${LIBTORRENT_VERSION}.tar.gz
cd libtorrent-`echo ${LIBTORRENT_VERSION} | sed 's/\\./_/g'`/
if [[ "${CROSS_TRIPLE}" == *-linux-gnu* ]]; then
  # Keeps the 2.5 KB random generator out of thread-local storage: a library loaded into a running process (Kodi)
  # gets little of it, 32-bit ARM fails with "cannot allocate memory in static TLS block"
  sed -i 's/^#include "libtorrent\/random.hpp"$/&\n#include <memory>/; s/thread_local static std::mt19937 rng(seed);/thread_local static std::unique_ptr<std::mt19937> const holder(new std::mt19937(seed));\n\t\t\tstd::mt19937\& rng = *holder;/' src/random.cpp
  # Fails the build if a new libtorrent version changes this code
  grep -q '^#include <memory>' src/random.cpp
  grep -q 'rng = \*holder;' src/random.cpp
fi
./autotool.sh
sed -i 's/$PKG_CONFIG openssl --libs-only-/$PKG_CONFIG openssl --static --libs-only-/' ./configure
if [ -v LT_OSXCROSS ]; then
  export OSXCROSS_PKG_CONFIG_PATH=${CROSS_ROOT}/lib/pkgconfig/
fi
# Keeps Linux builds on glibc 2.28: GCC 10+ libstdc++ built against glibc 2.30+ headers calls pthread_*_clock* (glibc 2.30),
# without these switches it uses the older calls. Same in libtorrent.swigcxx.
cat > ${CROSS_ROOT}/include/ltgo_glibc_compat.h <<'EOF'
#if defined(__cplusplus) && defined(__has_include)
#if __has_include(<bits/c++config.h>)
#include <bits/c++config.h>
#undef _GLIBCXX_USE_PTHREAD_COND_CLOCKWAIT
#undef _GLIBCXX_USE_PTHREAD_MUTEX_CLOCKLOCK
#undef _GLIBCXX_USE_PTHREAD_RWLOCK_CLOCKLOCK
#endif
#endif
EOF
LT_CXXFLAGS="${LT_CXXFLAGS} -include ${CROSS_ROOT}/include/ltgo_glibc_compat.h"
LT_CFLAGS="${CFLAGS} -O2 ${LT_FLAGS}"
# The C++ standard is given: a cross build cannot run configure's probe for the default one and falls back to C++11,
# which changes the ABI against the C++14 wrapper
CC=${LT_CC} CXX=${LT_CXX} \
CFLAGS="${LT_CFLAGS}" \
CXXFLAGS="${CXXFLAGS} ${LT_CXXFLAGS} ${LT_CFLAGS}" \
LIBS="${LT_LIBS}" \
run ./configure \
    --enable-static \
    --disable-shared \
    --disable-deprecated-functions \
    --with-cxx-standard=14 \
    --host=${CROSS_TRIPLE} \
    --prefix=${CROSS_ROOT} \
    --with-boost=${CROSS_ROOT} --with-boost-libdir=${CROSS_ROOT}/lib ${LT_OPTS} || (cat config.log && exit 1)
run make -j $(cat /proc/cpuinfo | grep processor | wc -l) && make install
rm -rf `pwd`
