FROM elementumorg/cross-compiler:windows-x64 AS base

RUN mkdir -p /build
WORKDIR /build
COPY scripts/common.sh /build/

# Every component is built in its own stage or layer and declares only its own versions,
# so a version change rebuilds that component and what is linked with it, not the others
FROM base AS boost
ARG BOOST_VERSION
ARG BOOST_VERSION_FILE
ARG BOOST_SHA256
COPY scripts/build-boost.sh /build/
ENV BOOST_CC="gcc"
ENV BOOST_CXX="c++"
ENV BOOST_OS="mingw64"
ENV BOOST_TARGET_OS="windows"
ENV BOOST_OPTS="address-model=64 architecture=x86 threadapi=win32"
RUN ./build-boost.sh

FROM base AS swig
ARG SWIG_VERSION
ARG SWIG_SHA256
COPY scripts/build-swig.sh /build/
RUN ./build-swig.sh

FROM base AS golang
ARG GOLANG_VERSION
ARG GOLANG_SHA256
ARG GOLANG_BOOTSTRAP_VERSION
ARG GOLANG_BOOTSTRAP_SHA256
COPY scripts/build-golang.sh /build/
ENV GOROOT_BOOTSTRAP="/usr/go"
ENV GOLANG_CC="${CROSS_TRIPLE}-cc"
ENV GOLANG_CXX="${CROSS_TRIPLE}-c++"
ENV GOLANG_OS="windows"
ENV GOLANG_ARCH="amd64"
RUN ./build-golang.sh

FROM base AS ffmpeg
ARG FFMPEG_VERSION
ARG FFMPEG_SHA256
ARG OPENH264_VERSION
ARG OPENH264_SHA256
ARG DAV1D_VERSION
ARG DAV1D_SHA256
COPY scripts/build-ffmpeg.sh /build/
RUN ./build-ffmpeg.sh

FROM base

# Install OpenSSL
ARG OPENSSL_VERSION
ARG OPENSSL_SHA256
COPY scripts/build-openssl.sh /build/
ENV OPENSSL_OPTS="mingw64"
RUN ./build-openssl.sh

COPY --from=boost ${CROSS_ROOT}/include/boost ${CROSS_ROOT}/include/boost
COPY --from=boost ${CROSS_ROOT}/lib/libboost_*.a ${CROSS_ROOT}/lib/
COPY --from=boost ${CROSS_ROOT}/lib/cmake ${CROSS_ROOT}/lib/cmake

# Install libtorrent
ARG LIBTORRENT_VERSION
COPY scripts/build-libtorrent.sh /build/
ENV LT_CC="${CROSS_TRIPLE}-cc"
ENV LT_CXX="${CROSS_TRIPLE}-c++"
ENV LT_FLAGS="-lmswsock -DUNICODE -D_UNICODE -DWIN32 -DWIN32_LEAN_AND_MEAN -DIPV6_TCLASS=39 -D_WIN32_WINNT=0x0600"
ENV LT_CXXFLAGS="-std=c++14"
ENV LT_LIBS="-lmswsock -liphlpapi"
RUN ./build-libtorrent.sh

# Last, libtorrent does not depend on them
COPY --from=swig ${CROSS_ROOT}/bin/swig ${CROSS_ROOT}/bin/ccache-swig ${CROSS_ROOT}/bin/
COPY --from=swig ${CROSS_ROOT}/share/swig ${CROSS_ROOT}/share/swig
COPY --from=golang ${CROSS_ROOT}/go ${CROSS_ROOT}/go
COPY --from=ffmpeg /ffmpeg/ /
ENV PATH="${PATH}:/usr/local/go/bin"
