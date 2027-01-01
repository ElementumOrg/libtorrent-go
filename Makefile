PROJECT = elementumorg
NAME = libtorrent-go
GO_PACKAGE = github.com/ElementumOrg/$(NAME)
CC = cc
CXX = c++
PKG_CONFIG = pkg-config
DOCKER = docker
DOCKER_IMAGE = $(NAME)
PLATFORMS = \
	android-arm \
	android-arm64 \
	android-x64 \
	android-x86 \
	linux-armv6 \
	linux-armv7 \
	linux-armv7_softfp \
	linux-arm64 \
	linux-x64 \
	linux-x86 \
	windows-x64 \
	windows-x86 \
	darwin-x64 \
	darwin-arm64

LOCALPLATFORM=linux-x64
LOCALDEST=$(shell pwd)/local-env/

BOOST_VERSION = 1.72.0
BOOST_VERSION_FILE = $(shell echo $(BOOST_VERSION) | sed s/\\./_/g)
BOOST_SHA256 = 59c9b274bc451cf91a9ba1dd2c7fdcaf5d60b1b3aa83f2c9fa143417cc660722

OPENSSL_VERSION = 3.5.10
OPENSSL_SHA256 = 809c73022dfbda5dc7c6c6908cb838d59cbbace61c02f4e6b5cbf0b3c456ca03

SWIG_TAG = 4.6.0
SWIG_VERSION = 1af9fdd94243b546e81330389062559cb1b69f1a # Pre-Release 4.6.0
SWIG_SHA256 = 10cef498f236eec0d1752e7a69dadc90c46437cec1e54b4c198caaf1599bcea3

GOLANG_VERSION = 1.27.5
GOLANG_SHA256 = 72b8bac669666b1a72706f0703babf8936f316183afd4cdc479adb2a59b34779

# linux-amd64 version, used for building Go from source
GOLANG_BOOTSTRAP_VERSION = 1.24.6
GOLANG_BOOTSTRAP_SHA256 = bbca37cc395c974ffa4893ee35819ad23ebb27426df87af92e93a9ec66ef8712

# FFmpeg with Jellyfin's patches, and what it uses to convert films in Elementum
FFMPEG_VERSION = 8.1.4-1
FFMPEG_SHA256 = a9eb0f7cab48da8c6f609fb5aee7ec71a4df33354a6e173b4c1ac8395fffb925
OPENH264_VERSION = 2.7.0
OPENH264_SHA256 = 5178775c8b440073e70920e97d195efff721c0e56d0a78cc82c919e95d54924d
DAV1D_VERSION = 1.6.0
DAV1D_SHA256 = bf6e056c1260cd0de03bacc41a49c738809750c7c3544ec2629070dc512562b7

LIBTORRENT_VERSION = 2e537ee7afcfa92d02862d81c53db2a363bfdd1e # v1.2.20

# Component version variables written as export lines into the local-env .env file
ENV_VARS = \
	BOOST_VERSION \
	BOOST_VERSION_FILE \
	BOOST_SHA256 \
	OPENSSL_VERSION \
	OPENSSL_SHA256 \
	SWIG_TAG \
	SWIG_VERSION \
	SWIG_SHA256 \
	GOLANG_VERSION \
	GOLANG_SHA256 \
	GOLANG_BOOTSTRAP_VERSION \
	GOLANG_BOOTSTRAP_SHA256 \
	FFMPEG_VERSION \
	FFMPEG_SHA256 \
	OPENH264_VERSION \
	OPENH264_SHA256 \
	DAV1D_VERSION \
	DAV1D_SHA256 \
	LIBTORRENT_VERSION

# Build export lines, stripping value whitespace and removing foreach's inter-line spaces
ENV_EXPORTS = $(subst \n ,\n,$(foreach v,$(ENV_VARS),export $(v)="$(strip $($(v)))"\n))

ifeq ($(GOPATH),)
	GOPATH = $(shell go env GOPATH)
endif

include platform_host.mk

ifneq ($(CROSS_TRIPLE),)
	CC := $(CROSS_TRIPLE)-$(CC)
	CXX := $(CROSS_TRIPLE)-$(CXX)
endif

include platform_target.mk

ifeq ($(TARGET_ARCH), x86)
	GOARCH = 386
else ifeq ($(TARGET_ARCH), x64)
	GOARCH = amd64
else ifeq ($(TARGET_ARCH), arm)
	GOARCH = arm
	GOARM = 6
else ifeq ($(TARGET_ARCH), armv6)
	GOARCH = arm
	GOARM = 6
else ifeq ($(TARGET_ARCH), armv7)
	GOARCH = arm
	GOARM = 7
	PATH_SUFFIX = v7
	PKGDIR = -pkgdir /go/pkg/linux_armv7
else ifeq ($(TARGET_ARCH), arm64)
	GOARCH = arm64
	GOARM =
endif

ifeq ($(TARGET_OS), windows)
	GOOS = windows
else ifeq ($(TARGET_OS), darwin)
	GOOS = darwin
else ifeq ($(TARGET_OS), linux)
	GOOS = linux
	ifeq ($(CROSS_TRIPLE),)
		CC = gcc
		CXX = g++
	endif
else ifeq ($(TARGET_OS), android)
	GOOS = android
	ifeq ($(TARGET_ARCH), armv6)
		GOARM = 7
	else
		GOARM =
	endif
	GO_LDFLAGS += -flto -extldflags=-pie
endif

ifneq ($(CROSS_ROOT),)
	CROSS_CFLAGS = -I$(CROSS_ROOT)/include -I$(CROSS_ROOT)/$(CROSS_TRIPLE)/include
	CROSS_LDFLAGS = -L$(CROSS_ROOT)/lib
	PKG_CONFIG_PATH = $(CROSS_ROOT)/lib/pkgconfig
endif

LIBTORRENT_CFLAGS = $(CFLAGS) $(shell PKG_CONFIG_PATH=$(PKG_CONFIG_PATH) $(PKG_CONFIG) --cflags libtorrent-rasterbar)
LIBTORRENT_LDFLAGS = $(LDFLAGS) $(shell PKG_CONFIG_PATH=$(PKG_CONFIG_PATH) $(PKG_CONFIG) --static --libs libtorrent-rasterbar)
DEFINE_IGNORES = __STDC__|_cdecl|__cdecl|_fastcall|__fastcall|_stdcall|__stdcall|__declspec
CC_DEFINES = $(shell echo | $(CC) -dM -E - | grep -v -E "$(DEFINE_IGNORES)" | sed -E "s/\#define[[:space:]]+([a-zA-Z0-9_()]+)[[:space:]]+(.*)/-D\1="\2"/g" | tr '\n' ' ')

ifeq ($(TARGET_OS), windows)
	CC_DEFINES += -DSWIGWIN
	CC_DEFINES += -D_WIN32_WINNT=0x0600
	ifeq ($(TARGET_ARCH), x64)
		CC_DEFINES += -DSWIGWORDSIZE32
	endif
else ifeq ($(TARGET_OS), darwin)
	CC = $(CROSS_ROOT)/bin/$(CROSS_TRIPLE)-clang
	CXX = $(CROSS_ROOT)/bin/$(CROSS_TRIPLE)-clang++
	CC_DEFINES += -DSWIGMAC
else ifeq ($(TARGET_OS), android)
	CC = $(CROSS_ROOT)/bin/$(CROSS_TRIPLE)-clang
	CXX = $(CROSS_ROOT)/bin/$(CROSS_TRIPLE)-clang++
	GO_LDFLAGS = -flto -extldflags=-pie
	ifeq ($(TARGET_ARCH), arm64)
		CC_DEFINES = -DSWIGWORDSIZE64
	endif
else ifeq ($(TARGET_OS), linux)
	GO_LDFLAGS += -flto
	ifeq ($(TARGET_ARCH), arm64)
		CC_DEFINES = -DSWIGWORDSIZE64
	endif
endif

DOCKER_GOPATH = "/go"
DOCKER_WORKDIR = "$(DOCKER_GOPATH)/src/$(GO_PACKAGE)"
DOCKER_GOCACHE = "/tmp/.cache"

WORKDIR = "$(shell pwd)"
LIBTORRENT_GENERATED = "$(WORKDIR)/.debug"
LIBTORRENT_SWIG = "$(WORKDIR)/.debug/libtorrent_swig.go"
LIBTORRENT_CXX = "$(WORKDIR)/.debug/libtorrent_wrap.cxx"
WORK = $(WORKDIR)/work

OUT_PATH = $(GOPATH)/pkg/$(GOOS)_$(GOARCH)$(PATH_SUFFIX)
OUT_LIBRARY = $(OUT_PATH)/$(GO_PACKAGE).a

USERGRP = "$(shell id -u):$(shell id -g)"

# Run platform builds in parallel (`make JOBS=1 ...` for one at a time). -j is passed to a sub-make
# rather than set globally, because this Makefile also runs inside the build containers.
JOBS ?= 4

.PHONY: $(PLATFORMS) local-env build all envs

all:
	$(MAKE) -j$(JOBS) --output-sync=target $(PLATFORMS)

$(PLATFORMS):
ifeq ($@, all)
	$(MAKE) all
else
	$(DOCKER) run --rm \
	-u $(USERGRP) \
	-v "$(GOPATH)":$(DOCKER_GOPATH) \
	-v $(WORKDIR):$(DOCKER_WORKDIR) \
	-w $(DOCKER_WORKDIR) \
	-e GOCACHE=$(DOCKER_GOCACHE) \
	-e GOPATH=$(DOCKER_GOPATH) \
	$(PROJECT)/$(DOCKER_IMAGE):$@ make re
endif

build-local:
ifeq ($(PLATFORM),)
	$(MAKE) build-local PLATFORM=linux-x64
else
	$(DOCKER) run --rm \
	-u $(USERGRP) \
	-v "$(GOPATH)":$(DOCKER_GOPATH) \
	-v $(WORKDIR):$(DOCKER_WORKDIR) \
	-w $(DOCKER_WORKDIR) \
	-e GOCACHE=$(DOCKER_GOCACHE) \
	-e GOPATH=$(DOCKER_GOPATH) \
	$(PROJECT)/$(DOCKER_IMAGE):$(PLATFORM) bash -c \
	'make re OPTS=-work'
endif

debug:
ifeq ($(PLATFORM),)
	$(MAKE) debug PLATFORM=linux-x64
else
	$(DOCKER) run --rm \
	-u $(USERGRP) \
	-v "$(GOPATH)":$(DOCKER_GOPATH) \
	-v $(WORKDIR):$(DOCKER_WORKDIR) \
	-w $(DOCKER_WORKDIR) \
	-e GOCACHE=$(DOCKER_GOCACHE) \
	-e GOPATH=$(DOCKER_GOPATH) \
	$(PROJECT)/$(DOCKER_IMAGE):$(PLATFORM) bash -c \
	'make re OPTS=-work; \
	cp -rf /tmp/go-build* $(DOCKER_WORKDIR)/work';
	mkdir -p $(LIBTORRENT_GENERATED);
	cp $(WORK)/*/libtorrent_wrap.cxx $(LIBTORRENT_CXX);
	cp $(WORK)/*/_libtorrent_swig.go $(LIBTORRENT_SWIG)
endif

build:
	SWIG_FLAGS='$(CC_DEFINES) $(LIBTORRENT_CFLAGS)' \
	CC=$(CC) CXX=$(CXX) \
	PKG_CONFIG_PATH=$(PKG_CONFIG_PATH) \
	CGO_ENABLED=1 \
	GOOS=$(GOOS) GOARCH=$(GOARCH) GOARM=$(GOARM) \
	PATH=.:$$PATH \
	go install $(OPTS) -v -ldflags '$(GO_LDFLAGS)' -x $(PKGDIR)

clean:
	rm -rf $(OUT_LIBRARY) $(WORK) $(LIBTORRENT_SWIG)

re: clean build

retest:
	$(DOCKER) run --rm \
	-v $(GOPATH):/go \
	-v $(shell pwd):/go/src/$(GO_PACKAGE) \
	-w /go/src/$(GO_PACKAGE) \
	-e GOPATH=/go \
	$(PROJECT)/$(DOCKER_IMAGE):linux-x64 make runtest

runtest:
	CC=${CC} CXX=$(CXX) \
	PKG_CONFIG_PATH=$(PKG_CONFIG_PATH) \
	CGO_ENABLED=1 \
	GOOS=$(GOOS) GOARCH=$(GOARCH) GOARM=$(GOARM) \
	PATH=.:$$PATH \
	cd test; go run -x test.go; cd ..

local-env:
	mkdir -p $(LOCALDEST)
	$(MAKE) env PLATFORM=$(LOCALPLATFORM)
	$(DOCKER) run --rm \
	-v $(LOCALDEST):/local-env \
	$(PROJECT)/$(DOCKER_IMAGE):$(LOCALPLATFORM) /bin/bash -c "rm -rf /local-env/*; /bin/cp -rf /usr/$(CROSS_TRIPLE)/* /local-env/; chmod -R 777 /local-env/lib/pkgconfig"
	sed -i 's|/usr/$(CROSS_TRIPLE)|$(LOCALDEST)|g' $(LOCALDEST)/lib/pkgconfig/*.pc
	@printf '%b' '$(ENV_EXPORTS)' > $(LOCALDEST)/.env
	@echo ">>> Wrote $(LOCALDEST)/.env with component versions (source it with: source $(LOCALDEST)/.env)"
	echo ">>> Run 'make re' to compile libtorrent-go locally"

# ENV_OPTS: more options for docker build, CI gives its build cache with it
env:
	$(DOCKER) build $(ENV_OPTS) \
		--build-arg BOOST_VERSION=$(BOOST_VERSION) \
		--build-arg BOOST_VERSION_FILE=$(BOOST_VERSION_FILE) \
		--build-arg BOOST_SHA256=$(BOOST_SHA256) \
		--build-arg OPENSSL_VERSION=$(OPENSSL_VERSION) \
		--build-arg OPENSSL_SHA256=$(OPENSSL_SHA256) \
		--build-arg SWIG_VERSION=$(SWIG_VERSION) \
		--build-arg SWIG_SHA256=$(SWIG_SHA256) \
		--build-arg GOLANG_VERSION=$(GOLANG_VERSION) \
		--build-arg GOLANG_SHA256=$(GOLANG_SHA256) \
		--build-arg GOLANG_BOOTSTRAP_VERSION=$(GOLANG_BOOTSTRAP_VERSION) \
		--build-arg GOLANG_BOOTSTRAP_SHA256=$(GOLANG_BOOTSTRAP_SHA256) \
		--build-arg FFMPEG_VERSION=$(FFMPEG_VERSION) \
		--build-arg FFMPEG_SHA256=$(FFMPEG_SHA256) \
		--build-arg OPENH264_VERSION=$(OPENH264_VERSION) \
		--build-arg OPENH264_SHA256=$(OPENH264_SHA256) \
		--build-arg DAV1D_VERSION=$(DAV1D_VERSION) \
		--build-arg DAV1D_SHA256=$(DAV1D_SHA256) \
		--build-arg LIBTORRENT_VERSION=$(LIBTORRENT_VERSION) \
		-t $(PROJECT)/$(DOCKER_IMAGE):$(PLATFORM) \
		-f docker/$(PLATFORM).Dockerfile docker

# One image at a time: each build already compiles on all cores, several at once run out of memory
envs: JOBS = 1
envs:
	$(MAKE) -j$(JOBS) --output-sync=target $(addprefix env-,$(PLATFORMS))

env-%:
	$(MAKE) env PLATFORM=$*

pull:
	docker pull $(PROJECT)/libtorrent-go:$(PLATFORM)

pull-all:
	for i in $(PLATFORMS); do \
		PLATFORM=$$i $(MAKE) pull; \
	done

pull-libtorrent:
	docker pull $(PROJECT)/libtorrent-go:$(PLATFORM)

pull-libtorrent-all:
	for i in $(PLATFORMS); do \
		PLATFORM=$$i $(MAKE) pull-libtorrent; \
	done

push:
	docker push $(PROJECT)/libtorrent-go:$(PLATFORM)

push-all:
	for i in $(PLATFORMS); do \
		PLATFORM=$$i $(MAKE) push; \
	done
