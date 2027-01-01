#!/usr/bin/env bash
# FFmpeg for converting films in Elementum, with OpenH264 (encodes the picture) and dav1d (decodes AV1), as static libraries.
# Everything goes to /ffmpeg${CROSS_ROOT}, the Dockerfiles copy it from there.
set -ex

scripts_path=$(dirname "$(readlink -f "$0")")
source "${scripts_path}/common.sh"

dest=/ffmpeg
jobs=$(nproc)

function download() { # url sha256: into the file "source"
  wget -q -O source "$1"
  echo "$2  source" | sha256sum -c -
}

# dav1d and OpenH264 build with Meson, their x86 assembly and FFmpeg's needs NASM
run apt-get update
run apt-get install -y --no-install-recommends meson ninja-build nasm

# The platform, all of it follows from the compiler's name
case ${CROSS_TRIPLE} in
  *-android*) os=android ;;
  *-mingw32) os=windows ;;
  *-darwin*) os=darwin ;;
  *) os=linux ;;
esac
# Kodi has an FFmpeg and a dav1d of its own in the process that loads Elementum's shared library: ours must not be seen there
cflags="-O2 -fPIC -fvisibility=hidden -DDAV1D_API= -ffunction-sections -fdata-sections"
# OpenH264's meson.build tells only its C files about the assembly. Its C++ files choose the functions, and would never use it
cxxflags=""
ffmpeg_opts=()
dav1d_opts=()
case ${os} in
  android | darwin) cxxlib=-lc++ ;;
  *) cxxlib=-lstdc++ ;;
esac
case ${CROSS_TRIPLE} in
  x86_64-*) family=x86_64 cpu=x86_64 cxxflags="-DX86_ASM" ;;
  i686-*) family=x86 cpu=i686 cxxflags="-DX86_ASM -DX86_32_ASM" ;;
  aarch64-*) family=aarch64 cpu=armv8-a ;;
  arm-linux-gnueabihf) # ARMv6 has no NEON
    family=arm cpu=armv6
    ffmpeg_opts+=(--cpu=arm1176jzf-s)
    dav1d_opts+=(-Denable_asm=false)
    ;;
  arm*)
    family=arm cpu=armv7-a
    ffmpeg_opts+=(--cpu=armv7-a)
    cxxflags="-DHAVE_NEON"
    ;;
esac
if [ "${CROSS_TRIPLE}" = armv7-linux-gnueabi ]; then
  cflags="${cflags} -march=armv7-a -mfloat-abi=softfp -mfpu=neon"
fi
if [ "${os}-${family}" = android-x86 ]; then
  ffmpeg_opts+=(--disable-asm) # 32-bit Android refuses text relocations, which this assembly has
fi

cc=$(command -v ${CROSS_TRIPLE}-gcc || command -v ${CROSS_TRIPLE}-clang)
cxx=$(command -v ${CROSS_TRIPLE}-g++ || command -v ${CROSS_TRIPLE}-clang++)
if [ -x "${CROSS_ROOT}/bin/${CROSS_TRIPLE}-clang" ]; then
  cc=${CROSS_ROOT}/bin/${CROSS_TRIPLE}-clang
  cxx=${cc}++
fi
tool() { command -v "${CROSS_TRIPLE}-$1"; }

meson_list() { printf "'%s'," "$@"; }
cat > cross.txt <<EOF
[binaries]
c = '${cc}'
cpp = '${cxx}'
ar = '$(tool ar)'
strip = '$(tool strip)'
pkgconfig = 'pkg-config'
[built-in options]
c_args = [$(meson_list ${cflags})]
cpp_args = [$(meson_list ${cflags} ${cxxflags})]
[host_machine]
system = '${os}'
cpu_family = '${family}'
cpu = '${cpu}'
endian = 'little'
EOF
meson_opts=(--cross-file ../cross.txt --prefix "${CROSS_ROOT}" --libdir lib --buildtype release --default-library static)

mkdir openh264
download "https://github.com/cisco/openh264/archive/refs/tags/v${OPENH264_VERSION}.tar.gz" "${OPENH264_SHA256}"
tar -xzf source -C openh264 --strip-components=1
cd openh264
run meson setup build "${meson_opts[@]}" -Dtests=disabled
# Names in assembly begin with _ on macOS, which meson.build does not tell NASM
if [ "${os}" = darwin ]; then export NASMENV=-DPREFIX; fi
# Only the library: its example programs are not needed and do not link everywhere
run ninja -C build -j "${jobs}" libopenh264.a
unset NASMENV
install -D -m 644 -t "${dest}${CROSS_ROOT}/lib" build/libopenh264.a
install -D -m 644 -t "${dest}${CROSS_ROOT}/lib/pkgconfig" build/meson-private/openh264.pc
# Meson does not write that C++ code needs its standard library
echo "Libs.private: ${cxxlib}" >> "${dest}${CROSS_ROOT}/lib/pkgconfig/openh264.pc"
install -D -m 644 -t "${dest}${CROSS_ROOT}/include/wels" codec/api/wels/*.h
cd ..

mkdir dav1d
download "https://downloads.videolan.org/pub/videolan/dav1d/${DAV1D_VERSION}/dav1d-${DAV1D_VERSION}.tar.xz" "${DAV1D_SHA256}"
tar -xJf source -C dav1d --strip-components=1
cd dav1d
run meson setup build "${meson_opts[@]}" "${dav1d_opts[@]}" -Denable_tools=false -Denable_tests=false
run ninja -C build -j "${jobs}"
DESTDIR=${dest} run ninja -C build install
cd ..

# Jellyfin's FFmpeg: the filter tonemapx turns HDR and Dolby Vision into SDR on the CPU
mkdir ffmpeg
download "https://github.com/jellyfin/jellyfin-ffmpeg/archive/refs/tags/v${FFMPEG_VERSION}.tar.gz" "${FFMPEG_SHA256}"
tar -xzf source -C ffmpeg --strip-components=1
cd ffmpeg
while read -r patch; do
  run patch -p1 -i "debian/patches/${patch}"
done < debian/patches/series

case ${os} in
  windows) target=mingw32 ;;
  *) target=${os} ;;
esac

demuxers="aac ac3 ass asf avi dts dtshd eac3 flac matroska mov mp3 mpegps mpegts ogg srt truehd wav webvtt"
decoders="h264 hevc libdav1d mpeg1video mpeg2video mpeg4 msmpeg4v2 msmpeg4v3 vc1 vp8 vp9 wmv1 wmv2 wmv3
  aac aac_latm ac3 alac dca eac3 flac mlp mp2 mp3 opus truehd vorbis wmapro wmav1 wmav2
  pcm_bluray pcm_dvd pcm_f32le pcm_s16be pcm_s16le pcm_s24be pcm_s24le pcm_s32le pcm_u8
  ass movtext subrip webvtt"
encoders="aac ac3 libopenh264"
parsers="aac aac_latm ac3 av1 dca flac h264 hevc mlp mpeg4video mpegaudio mpegvideo opus vc1 vorbis vp8 vp9"
bsfs="extract_extradata h264_mp4toannexb hevc_mp4toannexb vp9_superframe_split"
filters="bwdif format scale setparams tonemapx"
muxers="mp4 mpegts"
hwaccels=""

# The graphics card, on the systems where this was tried: it decodes and shrinks what is expensive to decode, and encodes
case ${os}-${family} in
  linux-x86_64)
    hwaccels="hevc_vaapi vp9_vaapi"
    encoders="${encoders} h264_vaapi"
    filters="${filters} hwdownload hwupload scale_vaapi"
    ffmpeg_opts+=(--enable-vaapi)
    # Only the headers, see libva.c
    run apt-get download libva-dev
    dpkg -x libva-dev_*.deb ../libva
    "${cc}" ${cflags} -I../libva/usr/include -c ../libva.c -o ../libva/libva.o
    "$(tool ar)" rcs "${dest}${CROSS_ROOT}/lib/libva.a" ../libva/libva.o
    for name in libva libva-drm; do
      printf 'Name: %s\nDescription: loads the one of the system\nVersion: 1.10.0\nLibs: -L%s/lib -lva -ldl\n' "${name}" "${CROSS_ROOT}" \
        > "${dest}${CROSS_ROOT}/lib/pkgconfig/${name}.pc"
    done
    cflags="${cflags} -I${PWD}/../libva/usr/include"
    ;;
  windows-*)
    hwaccels="hevc_d3d11va hevc_d3d11va2 vp9_d3d11va vp9_d3d11va2" # those without 2 are not used, but the Makefile compiles both only with them
    encoders="${encoders} h264_mf"
    filters="${filters} hwdownload scale_d3d11"
    ffmpeg_opts+=(--enable-d3d11va --enable-mediafoundation)
    ;;
esac

components=()
for kind in demuxer decoder encoder parser bsf filter muxer hwaccel; do
  list=${kind}s
  for name in ${!list}; do components+=("--enable-${kind}=${name}"); done
done

export PKG_CONFIG_LIBDIR=${dest}${CROSS_ROOT}/lib/pkgconfig PKG_CONFIG_PATH= PKG_CONFIG_SYSROOT_DIR=${dest}
# No network, files or devices: FFmpeg gets data only from Elementum's readers. LGPL, as neither --enable-gpl nor --enable-version3 is given
run ./configure --prefix="${CROSS_ROOT}" --enable-cross-compile --target-os=${target} --arch=${family} \
  --cc="${cc}" --cxx="${cxx}" --cross-prefix="${CROSS_TRIPLE}-" --ar="$(tool ar)" --nm="$(tool nm)" --ranlib="$(tool ranlib)" --pkg-config=pkg-config --pkg-config-flags=--static \
  --extra-cflags="${cflags}" --enable-pic --enable-static --disable-shared --disable-debug --disable-programs --disable-doc \
  --disable-everything --disable-autodetect --disable-network --disable-avdevice \
  --enable-libopenh264 --enable-libdav1d "${ffmpeg_opts[@]}" "${components[@]}"

# FFmpeg's configure leaves out what it cannot build with no more than a warning
for kind in demuxer decoder encoder parser bsf filter muxer hwaccel; do
  list=${kind}s
  for name in ${!list}; do
    if ! grep -qix "#define CONFIG_${name}_${kind} 1" config_components.h; then
      echo "FFmpeg was configured without the ${kind} ${name}" >&2
      exit 1
    fi
  done
done

run make -j "${jobs}"
run make install DESTDIR=${dest}
sed -i "s|${dest}${CROSS_ROOT}|${CROSS_ROOT}|g" "${dest}${CROSS_ROOT}"/lib/pkgconfig/*.pc
cd ..
rm -rf openh264 dav1d libva ffmpeg source cross.txt "${dest}${CROSS_ROOT}/share"
