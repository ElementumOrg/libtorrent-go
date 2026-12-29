FROM elementumorg/cross-compiler:linux-armv7_softfp

RUN mkdir -p /build
WORKDIR /build

ARG BOOST_VERSION
ARG BOOST_VERSION_FILE
ARG BOOST_SHA256
ARG OPENSSL_VERSION
ARG OPENSSL_SHA256
ARG SWIG_VERSION
ARG SWIG_SHA256
ARG GOLANG_VERSION
ARG GOLANG_SHA256
ARG GOLANG_BOOTSTRAP_VERSION
ARG GOLANG_BOOTSTRAP_SHA256
ARG LIBTORRENT_VERSION

COPY scripts/common.sh /build/

# Install Boost.System
COPY scripts/build-boost.sh /build/
ENV BOOST_CC="gcc"
ENV BOOST_CXX="c++"
ENV BOOST_OS="linux"
ENV BOOST_TARGET_OS="linux"
ENV BOOST_OPTS="cxxflags=-fPIC cflags=-fPIC -march=armv7-a -mfloat-abi=softfp"
RUN ./build-boost.sh

# Install OpenSSL
COPY scripts/build-openssl.sh /build/
ENV OPENSSL_OPTS="linux-armv4"
RUN ./build-openssl.sh

# Install SWIG
COPY scripts/build-swig.sh /build/
RUN ./build-swig.sh

# Install Golang
COPY scripts/build-golang.sh /build/
ENV GOLANG_CC="${CROSS_TRIPLE}-cc"
ENV GOLANG_CXX="${CROSS_TRIPLE}-c++"
ENV GOLANG_OS="linux"
ENV GOLANG_ARCH="arm"
ENV GOLANG_ARM="7"
RUN ./build-golang.sh
ENV PATH="${PATH}:/usr/local/go/bin"

# Install libtorrent
COPY scripts/build-libtorrent.sh /build/
ENV LT_CC="${CROSS_TRIPLE}-gcc"
ENV LT_CXX="${CROSS_TRIPLE}-g++"
ENV LT_PTHREADS="TRUE"
ENV LT_FLAGS="-fPIC"
ENV LT_CXXFLAGS="-std=c++14 -Wno-psabi -march=armv7-a -mfloat-abi=softfp"
RUN ./build-libtorrent.sh

# Links libstdc++ statically: this toolchain's one is built for ARMv5 and gives the std::exception_ptr symbols
# a version (CXXABI_1.3.11) that the libstdc++ of ARMv7 devices, like LG webOS, does not have
RUN rm "$(${CROSS_TRIPLE}-g++ -print-file-name=libstdc++.so)"
