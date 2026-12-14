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
